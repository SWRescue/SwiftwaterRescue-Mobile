// Seite «Fahrten» (nur neuer Server, nicht im Demo; Gegenstück zur gleichnamigen Seite der Web-App): offene Fahrten beantworten («Bist du
// gefahren?»), Fahrt starten, abschliessen und nachtragen, QR-Code am Fahrzeug scannen, Schaden melden, eigene letzte Fahrten korrigieren und
// der Erkennung ausserhalb von Einsätzen zustimmen. Alles ausser Scannen und Zustimmen geht auch ohne Netz (Fahrtenpuffer in ../fahrten.dart).
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../accounts.dart';
import '../api.dart';
import '../ausgang.dart' show voruebergehend;
import '../beacon.dart';
import '../fahrten.dart';
import '../fahrtwache.dart';
import '../i18n.dart';
import '../neu/ausbildungsmangel.dart';
import '../sys.dart';
import 'ctx.dart';
import 'mein_material.dart' show MatQrScannen, matIso, matZeit;
import 'ausbildungen.dart';
import 'raenge.dart';
import 'schaden.dart';
import 'store.dart';
import 'util.dart';

const _stufen = {'einsatzbereit': ('✓', 'einsatzbereit'), 'eingeschraenkt': ('⚠', 'eingeschränkt'), 'nicht_einsatzbereit': ('⛔', 'nicht einsatzbereit')};

/// Karte im Menü (ohne Einsatz): nur mit dem Modul «Fahrzeugakte»
Widget? fahrtenKarte(BuildContext c, IncStore s) => !s.api.neu || s.demo || !s.modul('fahrzeugakte') || !s.funktion('fahrzeugakte.fahrtenbuch')
    ? null
    : MCard(title: 'Fahrten', buttons: [
        OutlinedButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => FahrtenSeite(konto: s.acc, schaeden: s.funktion('fahrzeugakte.schaeden')))), child: const Text('🚐 Fahrten öffnen')),
      ], children: const [
        Mut('Fahrt starten, bestätigen oder nachtragen, QR-Code am Fahrzeug scannen und Schaden melden.'),
      ]);

void hinweis(BuildContext c, String text, {bool fehler = false}) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(text), backgroundColor: fehler ? accRed : null));

String fehlerText(Object e) => e is ApiError ? e.message : 'Unerwarteter Fehler';

/// Bereitschaft mit Grund, z. B. «⚠ eingeschränkt: Licht hinten defekt»
class Bereitschaft extends StatelessWidget {
  const Bereitschaft(this.stand, {super.key});
  final J stand;

  static String grund(J g) {
    final t = js(g['text']);
    return switch (g['art']) {
      'schaden_gesperrt' => '${tr('gesperrt')}: $t',
      'freigabe' => tr('Schaden behoben, Freigabe steht aus'),
      'beladung' => tr('Beladung: {0} fehlen').replaceAll('{0}', js(g['anzahl'])),
      'termin' => '${tr('überfällig')}: $t',
      _ => t,
    };
  }

  @override
  Widget build(BuildContext context) {
    final (sym, name) = _stufen[stand['stufe']] ?? _stufen['einsatzbereit']!;
    final g = jl(stand['gruende']).firstOrNull;
    return m.Text('$sym ${tr(name)}${g == null ? '' : ': ${grund(g)}'}', style: TextStyle(fontSize: 14, color: stand['stufe'] == 'nicht_einsatzbereit' ? accRed : null));
  }
}

/// Personen suchen und mehrere wählen; Gewählte stehen als Kärtchen darüber
class Personenwahl extends StatefulWidget {
  const Personenwahl({super.key, required this.titel, required this.personen, required this.gewaehlt, required this.onChanged, this.ich});
  final String titel;
  final List<J> personen;
  final List<String> gewaehlt;
  final ValueChanged<List<String>> onChanged;
  final String? ich;
  @override
  State<Personenwahl> createState() => _PersonenwahlState();
}

class _PersonenwahlState extends State<Personenwahl> {
  final _suche = TextEditingController();

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  String _name(String id) {
    final n = js(widget.personen.where((p) => p['id'] == id).firstOrNull?['name']);
    return id == widget.ich ? (n.isEmpty ? tr('Ich') : '$n (${tr('Ich')})') : n;
  }

  @override
  Widget build(BuildContext context) {
    final q = _suche.text.trim().toLowerCase();
    final treffer = q.isEmpty
        ? const <J>[]
        : widget.personen.where((p) => !widget.gewaehlt.contains(p['id']) && q.split(RegExp(r'\s+')).every(js(p['name']).toLowerCase().contains)).take(8).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.gewaehlt.isNotEmpty)
        Wrap(spacing: 6, children: [
          for (final id in widget.gewaehlt)
            InputChip(
                label: m.Text(_name(id)),
                deleteButtonTooltipMessage: trn('Entfernen'),
                onDeleted: () => widget.onChanged([...widget.gewaehlt]..remove(id))),
        ]),
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TextField(
              controller: _suche,
              autocorrect: false,
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(labelText: trn(widget.titel), hintText: trn('Person suchen …'), prefixIcon: const Icon(Icons.search), border: const OutlineInputBorder(), isDense: true),
              onChanged: (_) => setState(() {}))),
      for (final p in treffer)
        ListTile(
            dense: true,
            title: m.Text(_name(js(p['id'])), style: const TextStyle(fontSize: 16)),
            onTap: () {
              _suche.clear();
              widget.onChanged([...widget.gewaehlt, js(p['id'])]);
              setState(() {});
            }),
      if (q.isNotEmpty && treffer.isEmpty) const Mut('Keine Person gefunden'),
    ]);
  }
}

class FahrtenSeite extends StatefulWidget {
  const FahrtenSeite({super.key, required this.konto, this.api, this.puffer, this.schaeden = true});
  final Account konto;

  /// Schäden melden ist für die Organisation eingeschaltet
  final bool schaeden;

  /// im Test ersetzbar
  final Api? api;
  final Fahrtenpuffer? puffer;
  @override
  State<FahrtenSeite> createState() => _FahrtenSeiteState();
}

class _FahrtenSeiteState extends State<FahrtenSeite> {
  late final Api api = widget.api ?? widget.konto.api;
  late final Fahrtenpuffer puffer = widget.puffer ?? Fahrtenpuffer.fuer(widget.konto.id);
  J? _d;
  String? _err;
  bool _ohneNetz = false, _busy = false;

  /// Vorschlag, zu dem gerade andere Personen gewählt werden, und die Auswahl
  String? _andere;
  List<String> _gefragte = [];

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    await puffer.laden();
    try {
      final n = await puffer.nachsenden(api, sofort: true);
      final d = await api.call('trips/mine');
      await puffer.abgleichen(d);
      await puffer.standMerken(d);
      await Fahrtwache.standMerken(widget.konto.id, d);
      if (!mounted) return;
      setState(() => (_d = d, _err = null, _ohneNetz = false));
      if (n > 0) hinweis(context, tr(n == 1 ? 'Eine Meldung nachgesendet.' : '$n Meldungen nachgesendet.'));
    } catch (e) {
      final alt = _d ?? (voruebergehend(e) ? await puffer.stand() : null);
      if (mounted) setState(() => (_d = alt, _err = alt == null ? fehlerText(e) : null, _ohneNetz = alt != null));
    }
  }

  List<J> get _fahrzeuge => jl(_d?['fahrzeuge']);
  J? _wagen(Object? id) => _fahrzeuge.where((f) => f['id'] == id).firstOrNull;
  String get _ich => js(_d?['ich']);

  /// Wartet zu dieser Fahrt schon etwas auf Netz? Dann nicht nochmals fragen.
  bool _wartet(J f) => puffer.eintraege.any((e) => e.fahrtId == f['id']);

  Future<void> _tun(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) hinweis(context, fehlerText(e), fehler: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _absenden(PufferEintrag e, String ok) => _tun(() async {
        final da = await puffer.absenden(api, e);
        if (mounted) hinweis(context, da ? ok : 'Keine Verbindung: Die Meldung wartet auf dem Gerät und geht später hinaus.');
        await _laden();
      });

  Future<void> _antwort(J f, String art, [List<String>? personen]) async {
    if (art == 'verwerfen' && !await confirmDlg(context, 'Diese Fahrt entfernen?', ok: 'Keine Fahrt')) return;
    if (f['lokal'] == true) {
      await puffer.lokalVerwerfen(js(f['id']));
      if (mounted) setState(() {});
      return;
    }
    await _absenden(
        PufferEintrag('antwort', {'art': art, 'personIds': personen}, DateTime.now().millisecondsSinceEpoch, fahrtId: js(f['id']), titel: js(_wagen(f['fahrzeugId'])?['name'])),
        'Danke, ist notiert.');
    if (mounted) setState(() => (_andere = null, _gefragte = []));
  }

  /// Fahrt starten. Fehlt die Ausbildung (und allenfalls der Rang), nennt der Server, was fehlt, und die App fragt einmal nach. Ohne Netz
  /// beginnt die Fahrt auf dem Gerät.
  Future<void> _starten(J f, {String? kennung, bool trotzdem = false, bool rang = false}) => _tun(() async {
        Future<bool> trotz([Ausbildungsmangel? m]) => confirmDlg(context, m?.frage ?? 'Dir fehlt die nötige Ausbildung für dieses Fahrzeug.', ok: 'Trotzdem losfahren');
        try {
          await api.call('trips/start', body: {'fahrzeugId': kennung == null ? f['id'] : null, 'kennung': kennung, 'staende': null, 'ohneAusbildung': trotzdem, if (rang) 'rangBestaetigt': true});
        } on ApiError catch (e) {
          if (e.code == codeAusbildung && mounted) {
            if (await trotz(e.mangel)) return _starten(f, kennung: kennung, trotzdem: true, rang: e.mangel?.rang != null);
            return;
          }
          if (!voruebergehend(e)) rethrow;
          if (f['ausbildungFehlt'] == true && !trotzdem && (!mounted || !await trotz())) return;
          await puffer.lokalStarten(f, _ich);
        }
        if (mounted) hinweis(context, 'Fahrt gestartet. Gute Fahrt!');
        await _laden();
      });

  Future<void> _startWahl() async {
    final f = await showModalBottomSheet<J>(
        context: context,
        isScrollControlled: true,
        builder: (c) => SafeArea(
            child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.85),
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(12), children: [
                  Text('Fahrt starten', style: Theme.of(c).textTheme.titleMedium),
                  const Mut('Welches Fahrzeug? Beginn und Zählerstand sind gleich eingetragen.'),
                  for (final f in _fahrzeuge.where((f) => f['faehrt'] == true)) _fahrzeugKarte(f, knoepfe: [_startKnopf(f, () => Navigator.pop(c, f))]),
                ]))));
    if (f != null) await _starten(f);
  }

  bool _unterwegs(J f) => f['unterwegs'] == true || puffer.lokale.any((l) => l['fahrzeugId'] == f['id']);

  Widget _startKnopf(J f, VoidCallback los) => FilledButton(
      onPressed: _busy || _unterwegs(f) || f['faehrt'] != true ? null : los,
      child: Text(_unterwegs(f) ? 'unterwegs' : (f['ausbildungFehlt'] == true ? 'Trotzdem losfahren' : 'Losfahren')));

  Widget _fahrzeugKarte(J f, {List<Widget> knoepfe = const []}) => _Rahmen(farbe: f['farbe'], knoepfe: knoepfe, children: [
        m.Text(js(f['name']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        if (f['bereitschaft'] is Map) Bereitschaft(jm(f['bereitschaft'])),
        for (final z in jl(f['zaehler']))
          m.Text('${tr(zaehlerName(z))}: ${standText(letzterStand(f, js(z['schluessel'])), js(z['schluessel']))} ${zaehlerEinheit(f, js(z['schluessel']))}', style: const TextStyle(fontSize: 13)),
        if (f['ausbildungFehlt'] == true) const Text('⚠ Dir fehlt die nötige Ausbildung für dieses Fahrzeug.', style: TextStyle(color: accRed)),
      ]);

  Future<void> _formular({J? fahrt, String? fahrzeugId, PufferEintrag? eintrag}) async {
    final d = _d;
    if (d == null) return;
    final r = await Navigator.of(context).push<FahrtErgebnis>(
        MaterialPageRoute(builder: (_) => FahrtFormSeite(api: api, puffer: puffer, daten: d, fahrt: fahrt, fahrzeugId: fahrzeugId, eintrag: eintrag, schaeden: widget.schaeden)));
    if (r == null || !mounted) return;
    hinweis(context, r.gesendet ? 'Fahrt gespeichert.' : 'Keine Verbindung: Die Fahrt wartet auf dem Gerät und geht später hinaus.');
    if (r.schaden) {
      await _schaden(fahrzeugId: r.fahrzeugId, fahrtId: r.fahrtId);
    } else {
      await _laden();
    }
  }

  Future<void> _schaden({String? fahrzeugId, String? fahrtId}) async {
    final da = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => SchadenSeite(api: api, puffer: puffer, fahrzeuge: _fahrzeuge, fahrzeugId: fahrzeugId, fahrtId: fahrtId)));
    if (!mounted) return;
    if (da != null) hinweis(context, da ? 'Danke, der Schaden ist gemeldet.' : 'Keine Verbindung: Der Schaden wartet auf dem Gerät und geht später hinaus.');
    await _laden();
  }

  Future<void> _scannen() async {
    final roh = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => const MatQrScannen(text: 'QR-Code am Fahrzeug scannen.', ohneKamera: 'Ohne Zugriff auf die Kamera lässt sich kein QR-Code scannen. Wähle das Fahrzeug bei «Fahrt starten».')));
    if (roh == null || !mounted) return;
    await _tun(() async {
      final J f;
      try {
        f = await api.call('trips/scan', query: {'kennung': roh});
      } on ApiError catch (e) {
        if (!voruebergehend(e)) rethrow;
        throw ApiError(tr('Ohne Netz erkennt die App den QR-Code nicht. Wähle das Fahrzeug bei «Fahrt starten».'));
      }
      if (!mounted) return;
      final laufend = [...puffer.lokale, ...jl(_d?['offen'])].where((x) => x['status'] == 'laufend' && x['fahrzeugId'] == f['id'] && (x['fahrerIds'] as List? ?? const []).contains(_ich)).firstOrNull;
      final wahl = await showModalBottomSheet<String>(
          context: context,
          isScrollControlled: true,
          builder: (c) => SafeArea(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _fahrzeugKarte(f, knoepfe: [
                    laufend != null
                        ? FilledButton(onPressed: () => Navigator.pop(c, 'ende'), child: const Text('Fahrt abschliessen'))
                        : FilledButton(
                            onPressed: _unterwegs(f) || f['faehrt'] != true ? null : () => Navigator.pop(c, 'start'),
                            child: Text(_unterwegs(f) ? 'unterwegs' : (f['ausbildungFehlt'] == true ? 'Trotzdem losfahren' : 'Fahrt starten'))),
                    if (widget.schaeden) OutlinedButton(onPressed: () => Navigator.pop(c, 'schaden'), child: const Text('⚠ Schaden melden')),
                  ]))));
      if (!mounted) return;
      switch (wahl) {
        case 'ende':
          await _formular(fahrt: laufend);
        case 'start':
          // im Blatt steht der Hinweis schon, der Knopf heisst «Trotzdem losfahren»
          await _starten(f, kennung: roh, trotzdem: f['ausbildungFehlt'] == true);
        case 'schaden':
          await _schaden(fahrzeugId: js(f['id']));
      }
    });
  }

  /// Zustimmung zur Erkennung ausserhalb von Einsätzen: zuerst erklären, dann beim Server hinterlegen, dann die Berechtigungen
  Future<void> _zustimmen(bool an) async {
    if (an &&
        !await confirmDlg(context,
            'Sitzt du in einem Fahrzeug deiner Organisation, erkennt die App das am Beacon und misst im Hintergrund die Strecke. Danach fragt sie, ob du gefahren bist.\n\nGesendet werden Beginn, Ende, ungefähre Strecke, Fahrzeit und die Ortschaften am Anfang und am Ende. Dein Weg wird nicht gespeichert. Die Ortschaft fragt die App bei geo.admin.ch ab, auf etwa 1 km gerundet und ohne deinen Namen.\n\nDafür braucht sie den Standort «Immer» und Bluetooth. Du kannst das jederzeit ausschalten.',
            title: 'Fahrten ausserhalb von Einsätzen erkennen', ok: 'Zustimmen')) {
      return;
    }
    await _tun(() async {
      await api.call('trips/consent', body: {'on': an});
      final d = {...?_d, 'ausserhalbZugestimmt': an};
      await Fahrtwache.standMerken(widget.konto.id, d);
      if (mounted) setState(() => _d = d);
      if (an) {
        if (await locLevel() == locNone) await requestLocation();
        if (await locLevel() != locAlways) await requestBackgroundLocation();
        await requestBluetooth();
        // sonst darf Android die Messung nicht aus dem Hintergrund starten
        if (Platform.isAndroid && await batteryExempt() == false) await requestBatteryExempt();
      } else {
        await Fahrtwache.beenden();
      }
      await Beacons.ueberwachen();
      if (an && await locLevel() != locAlways && mounted) {
        hinweis(context, 'Die Erkennung braucht den Standort «Immer». Ändere das in den Einstellungen des Geräts.', fehler: true);
      }
    });
  }

  // ---------- Anzeige ----------

  Widget _offen(J f) {
    final w = _wagen(f['fahrzeugId']), laeuft = f['status'] == 'laufend', s = schaetzungText(f, w), mit = (f['mitgefuehrt'] as List? ?? const []).join(', ');
    return _Rahmen(farbe: w?['farbe'], knoepfe: [
      if (laeuft) ...[
        FilledButton(onPressed: _busy ? null : () => _formular(fahrt: f), child: const Text('Fahrt abschliessen')),
        OutlinedButton(onPressed: _busy ? null : () => _antwort(f, 'verwerfen'), child: const Text('Keine Fahrt')),
      ] else ...[
        FilledButton(onPressed: _busy ? null : () => _formular(fahrt: f), child: const Text('Ja, ich bin gefahren')),
        OutlinedButton(onPressed: _busy ? null : () => _antwort(f, 'mitgefahren'), child: const Text('Mitgefahren')),
        OutlinedButton(onPressed: _busy ? null : () => setState(() => (_andere = _andere == f['id'] ? null : js(f['id']), _gefragte = [])), child: const Text('Jemand anders')),
      ],
    ], children: [
      Text(laeuft ? 'Du bist unterwegs' : 'Bist du gefahren?', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      m.Text('${js(w?['name'])}${mit.isEmpty ? '' : ' ${tr('mit')} $mit'}'),
      m.Text('${matZeit(f['beginn'])}${f['ende'] == null ? '' : ' – ${matZeit(f['ende']).split(', ').last}'}${s.isEmpty ? '' : ', ${tr('ca.')} $s'}'),
      if (js(f['anlass'] ?? f['ziel']).isNotEmpty) m.Text(js(f['anlass'] ?? f['ziel']), style: const TextStyle(fontSize: 13)),
      if (f['lokal'] == true) const Mut('Ohne Netz gestartet: Die Fahrt geht mit dem Abschluss an den Server.'),
      if (_andere == f['id']) ...[
        const SizedBox(height: 8),
        Personenwahl(
            titel: 'Wer ist gefahren?', personen: jl(_d?['personen']).where((p) => p['id'] != _ich).toList(), gewaehlt: _gefragte, onChanged: (l) => setState(() => _gefragte = l)),
        Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(onPressed: _busy || _gefragte.isEmpty ? null : () => _antwort(f, 'andere', _gefragte), child: const Text('Nachfragen'))),
      ],
    ]);
  }

  Widget _wartend(PufferEintrag e) {
    final titel = switch (e.art) { 'schaden' => 'Schaden', 'antwort' => 'Antwort', _ => 'Fahrt' };
    return _Rahmen(farbe: e.fehler == null ? null : '#ff4d2e', knoepfe: [
      if (e.fehler != null) ...[
        FilledButton(
            onPressed: _busy
                ? null
                : () => _tun(() async {
                      await puffer.bestaetigen(e);
                      await _laden();
                    }),
            child: Text(wartendeFrage(e.code, e.mangel) != null ? 'Trotzdem speichern' : 'Nochmals senden')),
        if (e.art == 'fahrt') OutlinedButton(onPressed: _busy ? null : () => _formular(eintrag: e), child: const Text('Ändern')),
      ],
      OutlinedButton(
          onPressed: _busy
              ? null
              : () async {
                  if (!await confirmDlg(context, 'Diese Meldung wurde noch nicht gesendet. Wirklich verwerfen?', ok: 'Verwerfen', danger: true)) return;
                  await puffer.streichen(e);
                  if (mounted) setState(() {});
                },
          child: const Text('Verwerfen')),
    ], children: [
      m.Text('⏳ ${tr(titel)}${e.titel.isEmpty ? '' : ': ${e.titel}'}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      if (e.fehler == null)
        const Mut('Wartet auf Netz und geht dann von selbst hinaus.')
      else
        Text(wartendeFrage(e.code, e.mangel) ?? e.fehler!, style: const TextStyle(color: accRed)),
    ]);
  }

  Widget _letzte(J f) {
    final w = _wagen(f['fahrzeugId']), g = gefahrenText(f, w), was = js(f['anlass'] ?? f['ziel']);
    return _Rahmen(farbe: w?['farbe'], knoepfe: [
      if (f['bearbeitbar'] == true && !_wartet(f)) OutlinedButton(onPressed: _busy ? null : () => _formular(fahrt: f), child: const Text('Korrigieren')),
    ], children: [
      m.Text('${js(w?['name'])}${g.isEmpty ? '' : ' · $g'}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      if (istKorrektur(f)) const Align(alignment: Alignment.centerLeft, child: Chip2('Korrektur')),
      m.Text('${matZeit(f['beginn'])} · ${tr(fahrtZwecke[f['zweck']] ?? js(f['zweck']))}${was.isEmpty ? '' : ' · $was'}', style: const TextStyle(fontSize: 13)),
      if (rangLuecke(f['rang']) case final t?) RangHinweis(t),
      if (ausbildungLuecke(f['ausbildung']) case final t?) RangHinweis(t),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, titel = Theme.of(context).textTheme.titleMedium;
    final offen = [...puffer.lokale, ...jl(d?['offen']).where((f) => !_wartet(f))];
    final letzte = jl(d?['letzte']);
    return Scaffold(
        appBar: AppBar(title: const Text('Fahrten')),
        body: RefreshIndicator(
            onRefresh: _laden,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              if (_err != null) ...[
                Text(_err!, style: const TextStyle(color: accRed)),
                Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _laden, child: const Text('Erneut versuchen'))),
              ],
              if (d == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              for (final e in puffer.eintraege) _wartend(e),
              if (d != null) ...[
                if (_ohneNetz) const Mut('Keine Verbindung: Du siehst den letzten Stand. Fahrten und Schäden kannst du trotzdem erfassen.'),
                for (final f in offen) _offen(f),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(onPressed: _busy ? null : _startWahl, icon: const Icon(Icons.play_arrow), label: const Text('Fahrt starten')),
                  OutlinedButton.icon(onPressed: _busy ? null : _scannen, icon: const Icon(Icons.qr_code_scanner), label: const Text('QR-Code scannen')),
                  OutlinedButton.icon(onPressed: _busy ? null : () => _formular(), icon: const Icon(Icons.add), label: const Text('Fahrt nachtragen')),
                  if (widget.schaeden) OutlinedButton.icon(onPressed: _busy ? null : () => _schaden(), icon: const Icon(Icons.warning_amber), label: const Text('Schaden melden')),
                ]),
                const SizedBox(height: 16),
                Text('Meine letzten Fahrten', style: titel),
                if (letzte.isEmpty) const Mut('Noch keine Fahrten.'),
                for (final f in letzte) _letzte(f),
                if (d['ausserhalbErlaubt'] == true)
                  SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: d['ausserhalbZugestimmt'] == true,
                      onChanged: _busy || _ohneNetz ? null : _zustimmen,
                      title: const Text('Fahrten auch ausserhalb von Einsätzen erkennen'),
                      subtitle: const Text('Die App merkt am Beacon, dass du in einem Fahrzeug sitzt, und fragt danach, ob du gefahren bist. Dein Weg wird nicht gespeichert.')),
              ],
            ])));
  }
}

/// Eintrag einer Liste mit der Farbe des Fahrzeugs
class _Rahmen extends StatelessWidget {
  const _Rahmen({required this.children, this.knoepfe = const [], this.farbe});
  final List<Widget> children, knoepfe;
  final Object? farbe;
  @override
  Widget build(BuildContext context) => Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: hexColor(farbe), width: 5))),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            ...children,
            if (knoepfe.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 6, children: knoepfe)),
          ])));
}

typedef FahrtErgebnis = ({bool gesendet, bool schaden, String fahrzeugId, String? fahrtId});

/// Fahrt nachtragen, abschliessen, bestätigen oder korrigieren. [eintrag]: eine wartende, vom Server abgelehnte Fahrt ändern
class FahrtFormSeite extends StatefulWidget {
  const FahrtFormSeite({super.key, required this.api, required this.puffer, required this.daten, this.fahrt, this.fahrzeugId, this.eintrag, this.schaeden = true});
  final bool schaeden;
  final Api api;
  final Fahrtenpuffer puffer;
  final J daten;
  final J? fahrt;
  final String? fahrzeugId;
  final PufferEintrag? eintrag;
  @override
  State<FahrtFormSeite> createState() => _FahrtFormSeiteState();
}

class _FahrtFormSeiteState extends State<FahrtFormSeite> {
  late final J? f = widget.eintrag != null ? widget.eintrag!.body : widget.fahrt;
  late final List<J> _wahl = jl(widget.daten['fahrzeuge']).where((w) => w['faehrt'] == true || w['id'] == f?['fahrzeugId']).toList();
  late String? _fahrzeugId = f?['fahrzeugId'] as String? ?? widget.fahrzeugId ?? _wahl.firstOrNull?['id'] as String?;
  late DateTime _beginn = _lokal(f?['beginn']) ?? DateTime.now().subtract(const Duration(hours: 1));
  late DateTime _ende = _lokal(f?['ende']) ?? DateTime.now();
  late List<String> _fahrer = [for (final x in f?['fahrerIds'] as List? ?? const []) '$x'];
  late String _zweck = js(f?['zweck']).isEmpty ? 'anderes' : js(f?['zweck']);
  final _felder = <String, TextEditingController>{};
  final _staende = <String, Zaehlereingabe>{};
  Set<String> _vorschlag = {};
  bool _getankt = false, _voll = true, _busy = false;
  bool? _inOrdnung;
  final _codes = <String>{};
  String? _frage, _fehler;
  Ausbildungsmangel? _mangel; // zur Rückfrage

  bool get _korrigieren => widget.fahrt?['status'] == 'bestaetigt';
  J? get _wagen => _wahl.where((w) => w['id'] == _fahrzeugId).firstOrNull;
  List<J> get _zaehler => jl(_wagen?['zaehler']);

  static DateTime? _lokal(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

  TextEditingController _c(String k, [String wert = '']) => _felder[k] ??= TextEditingController(text: wert);

  @override
  void initState() {
    super.initState();
    if (_fahrer.isEmpty) _fahrer = [js(widget.daten['ich'])];
    for (final k in ['von', 'ziel', 'anlass', 'bemerkung']) {
      _c(k, js(f?[k]));
    }
    final t = f?['tankung'];
    if (t is Map) {
      _getankt = true;
      _voll = t['voll'] == true;
      _c('menge', zahlFeld(zahlOderNull(t['menge'])));
      _c('betrag', zahlFeld(zahlOderNull(t['betrag'])));
    }
    _staendeSetzen();
  }

  @override
  void dispose() {
    for (final c in _felder.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Beginn = letzter Stand, Ende aus der gemessenen Strecke vorgeschlagen; eine Korrektur lässt eine fehlende Angabe leer
  void _staendeSetzen() {
    _staende.clear();
    _vorschlag = {};
    for (final z in _zaehler) {
      final k = js(z['schluessel']);
      final s = f?['fahrzeugId'] == _fahrzeugId ? jl(f?['staende']).where((x) => x['zaehler'] == k).firstOrNull : null;
      final bekannt = zahlOderNull(s?['beginn']), vorbelegt = bekannt == null && !_korrigieren && widget.eintrag == null;
      final e = Zaehlereingabe(vorbelegt ? letzterStand(_wagen, k) : bekannt, zahlOderNull(s?['ende']));
      e.vorbelegt = vorbelegt && e.beginn != null;
      final v = dazuVorschlag(k, f);
      if (e.ende == null && e.beginn != null && v != null && !_korrigieren) {
        final war = e.vorbelegt;
        e.setzen(ZaehlerFeld.dazu, v);
        e.vorbelegt = war;
        _vorschlag.add(k);
      }
      _staende[k] = e;
      _zeigen(k, null);
    }
  }

  /// Gerechnete Werte in die Felder schreiben, ausser in das, das gerade bearbeitet wird
  void _zeigen(String k, ZaehlerFeld? ausser) {
    final e = _staende[k]!;
    for (final (feld, w) in [(ZaehlerFeld.beginn, e.beginn), (ZaehlerFeld.dazu, e.dazu), (ZaehlerFeld.ende, e.ende)]) {
      if (feld != ausser) _c('$k-${feld.name}').text = zahlFeld(w);
    }
  }

  Widget _zahlFeld(String k, ZaehlerFeld feld, String label) => Expanded(
      child: Padding(
          padding: const EdgeInsets.all(3),
          child: TextField(
              key: Key('$k-${feld.name}'),
              controller: _c('$k-${feld.name}'),
              // mit Vorzeichen: für Korrekturbuchungen
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(labelText: trn(label), border: const OutlineInputBorder(), isDense: true),
              onChanged: (t) => setState(() {
                    _staende[k]!.setzen(feld, zahlEingabe(t));
                    _vorschlag.remove(k);
                    _zeigen(k, feld);
                    _codes.clear();
                    _frage = null;
                  }))));

  Widget _text(String k, String label, int max, {int zeilen = 1, String? hint, bool zahl = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
          controller: _c(k),
          maxLength: max,
          minLines: 1,
          maxLines: zeilen,
          keyboardType: zahl ? const TextInputType.numberWithOptions(decimal: true) : null,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(labelText: trn(label), hintText: trn(hint), counterText: '', border: const OutlineInputBorder(), isDense: true)));

  Widget _zeit(String label, DateTime v, ValueChanged<DateTime> set) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
          onTap: () async {
            final d = await vergangenheitWaehlen(context, v);
            if (d != null && mounted) setState(() => set(d));
          },
          child: InputDecorator(
              decoration: InputDecoration(labelText: trn(label), border: const OutlineInputBorder(), isDense: true),
              child: Row(children: [Expanded(child: m.Text(matZeit(matIso(v)), style: const TextStyle(fontSize: 16))), const Icon(Icons.edit_calendar, size: 18)]))));

  String? _leer(String k) => _c(k).text.trim().isEmpty ? null : _c(k).text.trim();

  J _anfrage() => {
        'fahrzeugId': _fahrzeugId,
        'beginn': matIso(_beginn),
        'ende': matIso(_ende),
        'fahrerIds': _fahrer.isEmpty ? [js(widget.daten['ich'])] : _fahrer,
        'zweck': _zweck,
        'anlass': _leer('anlass'),
        'von': _leer('von'),
        'ziel': _leer('ziel'),
        'bemerkung': _leer('bemerkung'),
        'staende': [
          for (final e in _staende.entries)
            if (e.value.beginn != null || e.value.ende != null) {'zaehler': e.key, 'beginn': e.value.beginn, 'ende': e.value.ende},
        ],
        'inOrdnung': _inOrdnung,
        'tankung': _getankt ? {'zeit': null, 'menge': zahlEingabe(_c('menge').text) ?? 0, 'betrag': zahlEingabe(_c('betrag').text), 'stand': null, 'voll': _voll} : null,
        'trotzdemSpeichern': false,
        'ohneAusbildung': false,
      };

  Future<void> _speichern() async {
    if (_fahrzeugId == null) return;
    if (!_ende.isAfter(_beginn)) return setState(() => _fehler = 'Das Ende liegt nach dem Beginn, höchstens 14 Tage später.');
    if (_getankt && (zahlEingabe(_c('menge').text) ?? 0) <= 0) return setState(() => _fehler = 'Gib die Menge an.');
    // Ohne Netz sähe man den Fehler des Servers erst später
    if (_zaehler.any((z) => z['pflicht'] == true && _staende[js(z['schluessel'])]?.ende == null)) return setState(() => _fehler = 'Der Zählerstand am Ende fehlt.');
    // Jede Rückfrage gilt für sich: Wer den Stand bestätigt, wird nach der Ausbildung trotzdem gefragt
    if (_frage != null) _codes.addAll(bestaetigteCodes(_frage!, _mangel));
    setState(() => (_busy = true, _fehler = null));
    final alt = widget.eintrag, lokal = widget.fahrt?['lokal'] == true;
    final fahrtId = alt != null ? alt.fahrtId : (lokal ? null : widget.fahrt?['id'] as String?);
    final e = PufferEintrag('fahrt', mitBestaetigung(_anfrage(), _codes), DateTime.now().millisecondsSinceEpoch,
        fahrtId: fahrtId, lokalId: lokal ? js(widget.fahrt!['id']) : null, titel: js(_wagen?['name']));
    try {
      final gesendet = await widget.puffer.absenden(widget.api, e);
      if (alt != null) await widget.puffer.streichen(alt);
      if (!mounted) return;
      Navigator.pop<FahrtErgebnis>(context, (gesendet: gesendet, schaden: _inOrdnung == false, fahrzeugId: _fahrzeugId!, fahrtId: fahrtId));
    } catch (x) {
      if (!mounted) return;
      final code = x is ApiError ? x.code : null;
      setState(() {
        _busy = false;
        _frage = fahrtRueckfragen.containsKey(code) ? code : null;
        _mangel = x is ApiError ? x.mangel : null;
        _fehler = _frage == null ? fehlerText(x) : null;
      });
    }
  }

  Widget _zaehlerBlock(J z) {
    final k = js(z['schluessel']), e = _staende[k]!, einheit = zaehlerEinheit(_wagen, k);
    final zeit = _lokal(jl(_wagen?['staende']).where((s) => s['zaehler'] == k).firstOrNull?['zeit']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: m.Text('${tr(zaehlerName(z))}${einheit.isEmpty ? '' : ' ($einheit)'}${z['pflicht'] == true ? ' *' : ''}', style: const TextStyle(fontWeight: FontWeight.bold))),
      Row(children: [_zahlFeld(k, ZaehlerFeld.beginn, 'Beginn'), _zahlFeld(k, ZaehlerFeld.dazu, zaehlerDazu(k)), _zahlFeld(k, ZaehlerFeld.ende, 'Ende')]),
      if (_vorschlag.contains(k)) Mut(tr('Vorschlag aus der gemessenen Fahrt. Bitte ablesen.')),
      if (e.korrektur) Mut(tr('Korrekturbuchung: Der Stand sinkt von {0} auf {1}.').replaceAll('{0}', standText(e.beginn, k)).replaceAll('{1}', standText(e.ende, k))),
      if (e.vorbelegt && zeit != null && _beginn.isBefore(zeit))
        Mut(tr('Der Beginn ist der Stand vom {0}. Lag diese Fahrt davor, passe ihn an.').replaceAll('{0}', matZeit(matIso(zeit)))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final strom = _wagen?['treibstoff'] == 'strom';
    final einheit = switch (_wagen?['treibstoff']) { 'strom' => 'kWh', 'gas' => 'kg', _ => 'l' };
    return Scaffold(
        appBar: AppBar(title: Text(_korrigieren ? 'Fahrt korrigieren' : (widget.fahrt != null ? 'Fahrt abschliessen' : 'Fahrt nachtragen'))),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          FahrzeugFeld(
              fahrzeuge: _wahl,
              wert: _fahrzeugId,
              // eine laufende oder erkannte Fahrt gehört zu ihrem Fahrzeug
              onChanged: widget.fahrt != null
                  ? null
                  : (v) => setState(() {
                        _fahrzeugId = v;
                        _staendeSetzen();
                      })),
          _zeit('Beginn', _beginn, (d) => _beginn = d),
          _zeit('Ende', _ende, (d) => _ende = d),
          for (final z in _zaehler) _zaehlerBlock(z),
          const SizedBox(height: 8),
          Personenwahl(titel: 'Gefahren von', personen: jl(widget.daten['personen']), gewaehlt: _fahrer, ich: js(widget.daten['ich']), onChanged: (l) => setState(() => _fahrer = l)),
          _text('von', 'Von', 100),
          _text('ziel', 'Ziel', 100),
          Wrap(spacing: 6, children: [
            for (final z in fahrtZwecke.entries) ChoiceChip(label: Text(z.value), selected: _zweck == z.key, onSelected: (_) => setState(() => _zweck = z.key)),
          ]),
          _text('anlass', 'Anlass', 200),
          if (js(_wagen?['treibstoff']).isNotEmpty) ...[
            CheckboxListTile(
                contentPadding: EdgeInsets.zero, value: _getankt, onChanged: (v) => setState(() => _getankt = v == true), title: Text(strom ? 'Aufgeladen' : 'Getankt')),
            if (_getankt) ...[
              _text('menge', '${tr('Menge')} ($einheit)', 10, zahl: true),
              _text('betrag', 'Betrag (CHF)', 10, zahl: true),
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero, value: _voll, onChanged: (v) => setState(() => _voll = v == true), title: const Text('Voll getankt bzw. geladen (für den Verbrauch)')),
            ],
          ],
          _text('bemerkung', 'Bemerkung', 500, zeilen: 3),
          if (!_korrigieren && widget.schaeden && widget.daten['nachfrageOrdnung'] == true) ...[
            const Text('Fahrzeug in Ordnung?', style: TextStyle(fontWeight: FontWeight.bold)),
            Wrap(spacing: 6, children: [
              ChoiceChip(label: const Text('👍 Ja'), selected: _inOrdnung == true, onSelected: (_) => setState(() => _inOrdnung = true)),
              ChoiceChip(label: const Text('⚠ Schaden melden'), selected: _inOrdnung == false, onSelected: (_) => setState(() => _inOrdnung = false)),
            ]),
          ],
          if (_fehler ?? fahrtFrage(_frage, _mangel) case final t?) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(t, style: const TextStyle(color: accRed, fontSize: 16))),
          const SizedBox(height: 8),
          FilledButton(onPressed: _busy || _fahrzeugId == null ? null : _speichern, child: Text(_frage != null ? 'Trotzdem speichern' : 'Fahrt speichern')),
        ]));
  }
}
