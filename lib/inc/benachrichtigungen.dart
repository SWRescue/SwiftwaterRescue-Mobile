// Glocke: persönliche Hinweise der letzten 90 Tage (nur neuer Server, nicht im Demo; SWRescue/SwiftwaterRescue#421). Nicht Dringendes
// erscheint bei offener App nur hier, nie als Meldung über der Karte. Zahl am ☰-Knopf und in der Kopfzeile des Menüs, eigene Seite und
// Wahl je Bereich, wofür zusätzlich eine Meldung aufs Handy kommt. Alarme und Meldungen aus dem Einsatz stehen nie hier.
// Routen hinweise, hinweise/gelesen und hinweise/push der Brücke (Form der neuen API).
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart';
import '../i18n.dart';
import '../monitor.dart' show benachrichtigungStand, glockenKonten;
import '../ungelesen.dart';
import 'ctx.dart';
import 'fahrten.dart' show fehlerText;
import 'massnahmen.dart' show MassnahmenSeite;
import 'mitteilungen.dart' show MitteilungenSchalter, MitteilungenSeite;
import 'notfallkontakte.dart' show NotfallkontakteSeite;
import 'reservationen.dart' show ReservationenSeite;
import 'schichten.dart' show AlarmSchliesst, MeineSchichtenSeite;
import 'store.dart';
import 'stellvertretung.dart' show StellvertretungSeite;
import 'terminumfragen.dart' show TerminumfragenSeite;
import 'util.dart';
import 'verfuegbarkeit.dart' show AnfragenSeite;
import 'vorwarnung.dart' show VorwarnungSeite;

const _titel = 'Benachrichtigungen';
const _nachfrage = Duration(minutes: 5);

bool _fehlt(ApiError e) => e.status == 404 || e.status == 501; // älterer Server

/// Anzahl Ungelesener einer Einsatz-App. null = (noch) nicht bekannt oder älterer Server: dann gibt es keine Glocke.
class Glocke extends ChangeNotifier {
  Glocke._(this._s);
  final IncStore _s;
  static final _je = Expando<Glocke>();
  static Glocke von(IncStore s) => _je[s] ??= Glocke._(s);

  int? _ungelesen;
  int? get ungelesen => _ungelesen;
  bool get da => _ungelesen != null;
  int _lauf = 0;
  Timer? _takt;

  /// Solange die Einsatz-App offen ist: gleich, nach jedem Hinweis und alle paar Minuten nachfragen
  void start() {
    if (!_s.api.neu || _s.demo || _takt != null) return;
    benachrichtigungStand.addListener(laden);
    _takt = Timer.periodic(_nachfrage, (_) => laden());
    unawaited(laden());
  }

  void stop() {
    _takt?.cancel();
    _takt = null;
    benachrichtigungStand.removeListener(laden);
  }

  Future<void> laden() async {
    if (!_s.api.neu || _s.demo) return;
    final lauf = ++_lauf;
    try {
      final n = ji((await _s.api.call('hinweise', query: {'anzahl': '0'}))['ungelesen']) ?? 0;
      if (lauf == _lauf) setzen(n);
    } on ApiError catch (e) {
      if (lauf == _lauf && _fehlt(e)) setzen(null);
    } catch (_) {} // kein Netz: es bleibt beim letzten Stand
  }

  void setzen(int? n) {
    _lauf++; // eine noch laufende Abfrage ist älter
    n == null ? glockenKonten.remove(_s.acc.id) : glockenKonten.add(_s.acc.id);
    ungelesenSetzen(_s.acc.id, n);
    if (_ungelesen == n) return;
    _ungelesen = n;
    notifyListeners();
  }
}

/// Knopf in der Kopfzeile des Menüs ohne Einsatz
class GlockenKnopf extends StatelessWidget {
  const GlockenKnopf({super.key, required this.s, required this.tippen});
  final IncStore s;
  final VoidCallback tippen;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Glocke.von(s),
      builder: (_, _) => switch (Glocke.von(s).ungelesen) {
            null => const SizedBox.shrink(),
            final n => IconButton(
                key: const Key('glocke'),
                tooltip: trn(glockenText(n)),
                onPressed: tippen,
                icon: Badge(isLabelVisible: n > 0, backgroundColor: glockenBlau, textColor: Colors.white, label: ExcludeSemantics(child: m.Text(n > 99 ? '99+' : '$n')), child: const Icon(Icons.notifications))),
          });
}

const glockenBlau = Color(0xFF1668B0);
String glockenText(int n) => n == 0 ? _titel : 'Benachrichtigungen, $n ungelesen';

void benachrichtigungenOeffnen(BuildContext c, IncStore s) => Navigator.of(c).push(MaterialPageRoute(builder: (_) => BenachrichtigungenSeite(s: s)));

/// Titel und Text des Servers sind deutsch. Mit Schlüssel sind es feste Texte, die das Wörterbuch kennt; ohne sind es Inhalte (Namen,
/// Titel von Dokumenten) und bleiben, wie sie sind. Das gilt auch für eingesetzte Werte: Ein Fahrzeug namens «Boot» heisst überall so.
String hinweisText(J x, String feld) {
  var text = js(x[feld]);
  if (x['${feld}Schluessel'] == null) return text;
  final werte = [for (final w in jm(x['werte']).values.map(js)) if (RegExp(r'\p{L}{2}', unicode: true).hasMatch(w)) w]..sort((a, b) => b.length - a.length);
  String platz(int i) => String.fromCharCode(0xE000 + i); // Zeichen ohne Bedeutung, kommt in keinem Text vor
  for (final (i, w) in werte.indexed) {
    text = text.replaceFirst(w, platz(i));
  }
  text = tr(text);
  for (final (i, w) in werte.indexed) {
    text = text.replaceFirst(platz(i), w);
  }
  return text;
}

/// Was ein Eintrag öffnet: eine Seite der App, sonst die Seite des Servers in der Webansicht; null = nichts
sealed class Hinweisziel {}

class AppZiel extends Hinweisziel {
  AppZiel(this.seite);
  final Widget Function(IncStore s) seite;
}

class WebZiel extends Hinweisziel {
  WebZiel(this.seite);
  final String seite;
}

Hinweisziel? hinweisziel(J x) {
  final ziel = js(x['ziel']), schluessel = js(x['titelSchluessel']);
  switch (js(x['art'])) {
    case 'massnahme':
      return AppZiel((s) => MassnahmenSeite(s: s));
    case 'terminumfrage' when ziel.startsWith('meine-terminumfragen'): // sonst steht der Termin fest
      return AppZiel((s) => TerminumfragenSeite(s: s));
    case 'stellvertretung':
      return AppZiel((s) => StellvertretungSeite(s: s));
    case 'mitteilung':
      return AppZiel((s) => MitteilungenSeite(s: s));
    case 'schicht':
      return AppZiel((s) => MeineSchichtenSeite(s: s));
    case 'notfallkontakte':
      return AppZiel((s) => NotfallkontakteSeite(s: s));
    case 'vorwarnung':
      return AppZiel((s) => VorwarnungSeite(s: s));
    case 'verfuegbarkeit':
      return AppZiel((s) => AnfragenSeite(s: s));
    case 'fahrzeug' when const {'fahrzeug_reservation_ja', 'fahrzeug_reservation_nein', 'fahrzeug_absprache'}.contains(schluessel):
      return AppZiel((s) => ReservationenSeite(s: s));
  }
  return ziel.isEmpty ? null : WebZiel(ziel);
}

const _symbole = {
  'massnahme': Icons.task_alt,
  'terminumfrage': Icons.how_to_vote,
  'stellvertretung': Icons.swap_horiz,
  'sitzung': Icons.meeting_room,
  'mitteilung': Icons.campaign,
  'schicht': Icons.calendar_month,
  'fahrzeug': Icons.directions_car,
  'material': Icons.inventory_2,
  'dokument': Icons.description,
  'ausbildung': Icons.school,
  'budget': Icons.payments,
  'notfallkontakte': Icons.contact_phone,
  'sicherheitsmeldung': Icons.health_and_safety,
  'bereitschaft': Icons.groups,
  'einrichtung': Icons.settings_suggest,
  'vorwarnung': Icons.flood,
  'verfuegbarkeit': Icons.event_available,
};

String _z2(int n) => n.toString().padLeft(2, '0');

/// «Heute», «Gestern» oder das Datum
String tagTitel(DateTime d, DateTime jetzt) {
  final tage = DateTime.utc(jetzt.year, jetzt.month, jetzt.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  return switch (tage) { 0 => 'Heute', 1 => 'Gestern', _ => '${_z2(d.day)}.${_z2(d.month)}.${d.year}' };
}

/// Liste nach Tagen, neuste zuoberst. Ein Eintrag ist gelesen, wenn man ihn antippt; das erfährt niemand sonst.
class BenachrichtigungenSeite extends StatefulWidget {
  const BenachrichtigungenSeite({super.key, required this.s, this.uhr});
  final IncStore s;

  /// im Test ersetzbar
  final DateTime Function()? uhr;

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<BenachrichtigungenSeite> createState() => _BenachrichtigungenSeiteState();
}

class _BenachrichtigungenSeiteState extends State<BenachrichtigungenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  Glocke get _glocke => Glocke.von(store);
  List<J>? _liste;
  bool _nurUngelesen = false, _weitere = false, _laeuft = false;
  String? _err;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    BenachrichtigungenSeite.offen = store;
    benachrichtigungStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(BenachrichtigungenSeite.offen, store)) BenachrichtigungenSeite.offen = null;
    benachrichtigungStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() => _holen();

  Future<void> _holen({String? vor}) async {
    final lauf = ++_lauf;
    if (vor != null) setState(() => _laeuft = true);
    try {
      final d = await store.api.call('hinweise', query: {if (_nurUngelesen) 'ungelesen': '1', 'vor': ?vor});
      if (!mounted || lauf != _lauf) return;
      setState(() => (_liste = [if (vor != null) ...?_liste, ...jl(d['benachrichtigungen'])], _weitere = jb(d['weitere']), _err = null));
      _glocke.setzen(ji(d['ungelesen']) ?? 0);
    } on ApiError catch (e) {
      if (!mounted || lauf != _lauf) return;
      setState(() => _fehlt(e) ? (_liste = [], _err = null) : _err = e.message);
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    } finally {
      if (mounted && vor != null) setState(() => _laeuft = false);
    }
  }

  void _filtern(bool nur) {
    if (nur == _nurUngelesen) return;
    setState(() => (_nurUngelesen = nur, _liste = null, _err = null));
    unawaited(_laden());
  }

  /// Ohne Netz bleibt der Eintrag ungelesen; die nächste Abfrage zeigt es
  Future<void> _gelesen(J x) async {
    if (x['gelesen'] != null) return;
    setState(() => x['gelesen'] = DateTime.now().toUtc().toIso8601String());
    try {
      _glocke.setzen(ji((await store.api.call('hinweise/gelesen', body: {'ids': [x['id']]}))['ungelesen']) ?? 0);
    } catch (_) {
      if (mounted) setState(() => x['gelesen'] = null);
    }
  }

  Future<void> _alle() async {
    setState(() => _laeuft = true);
    try {
      _glocke.setzen(ji((await store.api.call('hinweise/gelesen', body: {'alle': true}))['ungelesen']) ?? 0);
      await _laden();
    } catch (e) {
      if (mounted) store.toast(fehlerText(e), 'err');
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  void _oeffnen(J x) {
    unawaited(_gelesen(x));
    switch (hinweisziel(x)) {
      case AppZiel(:final seite):
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => seite(store)));
      case WebZiel(:final seite):
        openWeb(context, store, 'ziel.html#$seite');
      case null:
    }
  }

  Widget _zeile(J x, DateTime? zeit) {
    final t = Theme.of(context), neu = x['gelesen'] == null, text = hinweisText(x, 'text'), farbe = t.colorScheme.onSurfaceVariant;
    return Semantics(
        label: neu ? trn('ungelesen') : null,
        child: ListTile(
            key: ValueKey('hinweis-${x['id']}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            leading: Icon(_symbole[js(x['art'])] ?? Icons.notifications, color: neu ? t.colorScheme.primary : farbe),
            title: m.Text(hinweisText(x, 'titel'), style: TextStyle(fontWeight: neu ? FontWeight.bold : FontWeight.normal)),
            subtitle: text.isEmpty ? null : m.Text(text),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (zeit != null) m.Text('${_z2(zeit.hour)}:${_z2(zeit.minute)}', style: TextStyle(fontSize: 12, color: farbe)),
              if (neu) Container(margin: const EdgeInsets.only(top: 6), width: 10, height: 10, decoration: const BoxDecoration(color: glockenBlau, shape: BoxShape.circle)),
            ]),
            onTap: () => _oeffnen(x)));
  }

  List<Widget> _nachTagen(List<J> l) {
    final out = <Widget>[], jetzt = (widget.uhr ?? DateTime.now)();
    String? tag;
    var zeilen = <Widget>[];
    void fertig() {
      if (zeilen.isNotEmpty) out.add(Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: zeilen)));
      zeilen = [];
    }

    for (final x in l) {
      final zeit = DateTime.tryParse(js(x['erstellt']))?.toLocal(), neu = zeit == null ? '' : tagTitel(zeit, jetzt);
      if (neu != tag) {
        fertig();
        tag = neu;
        out.add(Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
            child: Semantics(header: true, child: Text(neu, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)))));
      } else {
        zeilen.add(const Divider(height: 1));
      }
      zeilen.add(_zeile(x, zeit));
    }
    fertig();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final l = _liste;
    return Scaffold(
        appBar: AppBar(title: const Text(_titel), actions: [
          IconButton(
              key: const Key('hinweise-einstellen'),
              tooltip: trn('Einstellen'),
              icon: const Icon(Icons.tune),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PushWahlSeite(s: store)))),
        ]),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListenableBuilder(
                    listenable: _glocke,
                    builder: (_, _) {
                      final n = _glocke.ungelesen ?? 0;
                      return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                        const Mut('Was für dich in den letzten 90 Tagen eingetroffen ist.'),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          ChoiceChip(label: const Text('Alle'), selected: !_nurUngelesen, onSelected: (_) => _filtern(false)),
                          ChoiceChip(label: Text('Ungelesen ($n)'), selected: _nurUngelesen, onSelected: (_) => _filtern(true)),
                          if (n > 0) TextButton(onPressed: _laeuft ? null : _alle, child: const Text('Alle als gelesen')),
                        ]),
                        if (_err != null) ...[
                          Text(_err!, style: const TextStyle(color: accRed)),
                          Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
                        ] else if (l == null)
                          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                        if (l != null && l.isEmpty && _err == null)
                          Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Mut(_nurUngelesen ? 'Du hast alles gelesen.' : 'Zurzeit gibt es keine Benachrichtigungen.')),
                        if (l != null) ..._nachTagen(l),
                        if (_weitere && l != null && l.isNotEmpty)
                          Padding(padding: const EdgeInsets.only(top: 12), child: Center(child: smallBtn('Ältere anzeigen', _laeuft ? null : () => _holen(vor: js(l.last['erstellt']))))),
                      ]);
                    }))));
  }
}

class PushWahlSeite extends StatefulWidget {
  const PushWahlSeite({super.key, required this.s});
  final IncStore s;
  @override
  State<PushWahlSeite> createState() => _PushWahlSeiteState();
}

class _PushWahlSeiteState extends State<PushWahlSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text(_titel)),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [PushWahl(api: store.api)])));
}

const _bereiche = {
  'massnahmen': 'Massnahmen',
  'terminumfragen': 'Terminumfragen',
  'stellvertretung': 'Stellvertretungen',
  'sitzungen': 'Sitzungen',
  'mitteilungen': 'Mitteilungen',
  'schichten': 'Schichten',
  'fahrzeuge': 'Fahrzeuge',
  'material': 'Material',
  'dokumente': 'Dokumente',
  'ausbildung': 'Ausbildung',
  'budget': 'Budget und Spesen',
  'notfallkontakte': 'Notfallkontakte',
  'sicherheitsmeldungen': 'Sicherheitsmeldungen',
  'bereitschaft': 'Einsatzbereitschaft',
  'einrichtung': 'Einrichtung prüfen',
};

/// Wahl je Bereich, wofür zusätzlich eine Meldung aufs Handy kommt (Profil und «Einstellen»). Ein älterer Server kennt nur den Schalter
/// der Mitteilungen.
class PushWahl extends StatefulWidget {
  const PushWahl({super.key, required this.api});
  final Api api;
  @override
  State<PushWahl> createState() => _PushWahlState();
}

class _PushWahlState extends State<PushWahl> {
  List<J>? _wahl;
  bool _alt = false;
  String? _laeuft, _fehler;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    try {
      final w = jl((await widget.api.call('hinweise/push'))['bereiche']);
      if (mounted) setState(() => _wahl = w);
    } on ApiError catch (e) {
      if (mounted && _fehlt(e)) setState(() => _alt = true);
    } catch (_) {} // kein Netz: keine Schalter, statt einen falschen Stand zu zeigen
  }

  Future<void> _setzen(String bereich, bool an) async {
    setState(() => (_laeuft = bereich, _fehler = null));
    try {
      final w = jl((await widget.api.call('hinweise/push', body: {'bereich': bereich, 'push': an}))['bereiche']);
      if (mounted) setState(() => _wahl = w);
    } catch (e) {
      if (mounted) setState(() => _fehler = fehlerText(e));
      await _laden(); // z. B. inzwischen von der Organisation gesperrt
    } finally {
      if (mounted) setState(() => _laeuft = null);
    }
  }

  Widget _schalter(J x) {
    final b = js(x['bereich']), fest = !jb(x['aenderbar']);
    return SwitchListTile(
        key: ValueKey('push-$b'),
        contentPadding: EdgeInsets.zero,
        title: Text(_bereiche[b]!),
        subtitle: fest ? const Text('Deine Organisation lässt das Abschalten nicht zu.') : null,
        value: jb(x['push']),
        onChanged: fest || _laeuft != null ? null : (an) => _setzen(b, an));
  }

  @override
  Widget build(BuildContext context) {
    if (_alt) return MitteilungenSchalter(api: widget.api);
    final w = _wahl?.where((x) => _bereiche.containsKey(js(x['bereich']))).toList();
    if (w == null || w.isEmpty) return const SizedBox.shrink();
    final eigene = w.where((x) => !jb(x['verwaltung'])), verwaltung = w.where((x) => jb(x['verwaltung']));
    Widget titel(String t) => Padding(padding: const EdgeInsets.only(top: 10), child: Semantics(header: true, child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold))));
    return MCard(title: _titel, children: [
      const Mut('Alles steht an der Glocke 🔔. Wähle, wofür du zusätzlich eine Meldung aufs Handy willst:'),
      if (eigene.isNotEmpty) titel('Für dich'),
      ...eigene.map(_schalter),
      if (verwaltung.isNotEmpty) titel('Aufgaben in der Verwaltung'),
      ...verwaltung.map(_schalter),
      if (_fehler != null) Text(_fehler!, style: const TextStyle(color: accRed, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      const Mut('Diese Meldungen kommen zwischen 7 und 21 Uhr. Was nachts eintrifft, meldet die App gesammelt um 7 Uhr.', size: 12),
      const Mut('Alarme und Meldungen aus dem Einsatz kommen immer, ebenso Vorwarnungen und Verfügbarkeitsanfragen.', size: 12),
    ]);
  }
}
