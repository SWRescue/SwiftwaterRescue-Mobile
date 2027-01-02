// Notfallkontakte (nur neuer Server, nicht im Demo): eigene erfassen (höchstens drei, freiwillig, für alle Organisationen gleich) und sehen,
// wer sie abgerufen hat; im Einsatz die Kontakte einer Person mit Angabe des Grunds abrufen. Routen notfall/* der Brücke (Form der neuen API).
// Nichts davon protokollieren, vormerken oder auf dem Gerät ablegen: Abgerufene Kontakte verschwinden nach fünf Minuten.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../i18n.dart';
import '../monitor.dart' show notfallStand;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const _titel = 'Notfallkontakte';

/// Höchstens so viele Kontakte je Person
const notfallHoechstens = 3;

/// Nach dieser Zeit verschwinden abgerufene Kontakte vom Bildschirm.
const notfallAusblenden = Duration(minutes: 5);

const _gruende = {'verletzt': 'Verletzt oder vermisst', 'medizinisch': 'Medizinischer Notfall', 'anderer': 'Anderer Grund', 'auszug': 'Datenschutzauszug'};

String _z2(int n) => n.toString().padLeft(2, '0');
String _datum(DateTime d) => '${_z2(d.day)}.${_z2(d.month)}.${d.year}';
String _tag(Object? iso) => switch (DateTime.tryParse(js(iso))?.toLocal()) { null => '', final d => _datum(d) };
String _tagZeit(Object? iso) => switch (DateTime.tryParse(js(iso))?.toLocal()) { null => '', final d => '${_datum(d)}, ${_z2(d.hour)}:${_z2(d.minute)}' };

void _oeffnen(BuildContext c, IncStore s) => Navigator.of(c).push(MaterialPageRoute(builder: (_) => NotfallkontakteSeite(s: s)));

/// Karte im Profil: führt zu den eigenen Kontakten
Widget? notfallKarte(BuildContext c, IncStore s) => !s.api.neu || s.demo
    ? null
    : MCard(title: _titel, buttons: [
        OutlinedButton(onPressed: () => _oeffnen(c, s), child: const Text('Notfallkontakte öffnen')),
      ], children: const [
        Mut('Wen sollen wir anrufen, wenn dir etwas passiert? Die Angabe ist freiwillig und gilt in allen deinen Organisationen.'),
      ]);

/// Hinweis im Menü ohne Einsatz, wenn die eigenen Kontakte seit einem Jahr nicht bestätigt oder nicht mehr lesbar sind
class NotfallHinweis extends StatefulWidget {
  const NotfallHinweis({super.key, required this.s});
  final IncStore s;
  @override
  State<NotfallHinweis> createState() => _NotfallHinweisState();
}

class _NotfallHinweisState extends State<NotfallHinweis> {
  IncStore get s => widget.s;
  String? _text;

  @override
  void initState() {
    super.initState();
    notfallStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    notfallStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    if (!s.api.neu || s.demo || !s.funktion('org.notfallkontakte')) return;
    try {
      final d = await s.api.call('notfall/meine');
      final text = jb(d['unlesbar'])
          ? 'Deine Kontakte lassen sich nicht mehr entschlüsseln. Bitte erfasse sie neu.'
          : (jb(d['nachfragen']) ? 'Stimmen deine Notfallkontakte noch? Du hast sie seit einem Jahr nicht bestätigt.' : null);
      if (mounted) setState(() => _text = text);
    } catch (_) {} // älterer Server oder kein Netz: es bleibt beim letzten Stand
  }

  @override
  Widget build(BuildContext context) => _text == null || !s.funktion('org.notfallkontakte')
      ? const SizedBox.shrink()
      : MCard(title: _titel, buttons: [
          FilledButton(onPressed: () => _oeffnen(context, s), child: const Text('Jetzt prüfen')),
        ], children: [
          Text(_text!),
        ]);
}

/// Eingabefelder eines Kontakts
class _Zeile {
  _Zeile([J? k])
      : name = TextEditingController(text: js(k?['name'])),
        beziehung = TextEditingController(text: js(k?['beziehung'])),
        telefon = TextEditingController(text: js(k?['telefon']));
  final TextEditingController name, beziehung, telefon;

  J get wert => {'name': name.text.trim(), 'beziehung': beziehung.text.trim().isEmpty ? null : beziehung.text.trim(), 'telefon': telefon.text.trim()};
  bool get vollstaendig => name.text.trim().isNotEmpty && telefon.text.trim().isNotEmpty;

  void dispose() {
    name.dispose();
    beziehung.dispose();
    telefon.dispose();
  }
}

/// Eigene Notfallkontakte und wer sie abgerufen hat; auch Ziel der Meldung (Push «notfallkontakte»)
class NotfallkontakteSeite extends StatefulWidget {
  const NotfallkontakteSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<NotfallkontakteSeite> createState() => _NotfallkontakteSeiteState();
}

class _NotfallkontakteSeiteState extends State<NotfallkontakteSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  J? _d;
  List<_Zeile> _zeilen = [];
  String _gespeichert = '[]';
  bool _einverstanden = false, _laeuft = false;
  String? _err;
  (String text, bool fehler)? _meldung;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    NotfallkontakteSeite.offen = store;
    notfallStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(NotfallkontakteSeite.offen, store)) NotfallkontakteSeite.offen = null;
    notfallStand.removeListener(_laden);
    for (final z in _zeilen) {
      z.dispose();
    }
    super.dispose();
  }

  String get _eingabe => jsonEncode([for (final z in _zeilen) z.wert]);
  bool get _geaendert => _eingabe != _gespeichert;
  bool get _bereit => _zeilen.isEmpty || (_einverstanden && _zeilen.every((z) => z.vollstaendig));

  /// Stand des Servers zeigen; eine angefangene Eingabe bleibt stehen, ausser sie wurde eben gespeichert
  void _zeigen(J d, {bool ersetzen = false}) => setState(() {
        final behalten = !ersetzen && _d != null && _geaendert;
        _d = d;
        _err = null;
        if (behalten) return;
        final alt = _zeilen;
        _zeilen = [for (final k in jl(d['kontakte'])) _Zeile(k)];
        _gespeichert = _eingabe;
        _einverstanden = _zeilen.isNotEmpty;
        // Die Felder hängen noch bis zum nächsten Bild an den alten Eingaben
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final z in alt) {
            z.dispose();
          }
        });
      });

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final d = await store.api.call('notfall/meine');
      if (mounted && lauf == _lauf) _zeigen(d);
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    }
  }

  Future<void> _senden(String route, J? body, String ok) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _meldung = null));
    try {
      final d = await store.api.call(route, body: body);
      _lauf++; // eine noch laufende Abfrage kennt diese Änderung nicht
      if (mounted) {
        _zeigen(d, ersetzen: true);
        setState(() => _meldung = (ok, false));
      }
      notfallStand.value++; // Hinweis im Menü
    } catch (e) {
      if (mounted) setState(() => _meldung = (fehlerText(e), true));
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  void _neu() => setState(() {
        _zeilen.add(_Zeile());
        _einverstanden = false; // für neue Personen gilt die frühere Bestätigung nicht
      });

  void _entfernen(int i) {
    final z = _zeilen[i];
    setState(() => _zeilen.removeAt(i));
    WidgetsBinding.instance.addPostFrameCallback((_) => z.dispose());
  }

  void _hinauf(int i) => setState(() => _zeilen.insert(i - 1, _zeilen.removeAt(i)));

  Widget _feld(TextEditingController c, String name, int laenge, {String? beispiel, TextInputType? art, Key? key}) => TextField(
      key: key,
      controller: c,
      maxLength: laenge,
      keyboardType: art,
      autocorrect: false,
      enableSuggestions: false, // Angaben Dritter gehören nicht ins Wörterbuch der Tastatur
      decoration: InputDecoration(labelText: trn(name), hintText: trn(beispiel), counterText: ''),
      onChanged: (_) => setState(() {}));

  Widget _kontakt(int i) {
    final z = _zeilen[i];
    return Padding(
        key: ObjectKey(z),
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${i + 1}. Kontakt', style: const TextStyle(fontWeight: FontWeight.bold))),
            if (i > 0) IconButton(tooltip: trn('${i + 1}. Kontakt nach oben'), icon: const Icon(Icons.arrow_upward), onPressed: _laeuft ? null : () => _hinauf(i)),
            IconButton(tooltip: trn('${i + 1}. Kontakt entfernen'), icon: const Icon(Icons.close), onPressed: _laeuft ? null : () => _entfernen(i)),
          ]),
          _feld(z.name, 'Name', 80, key: ValueKey('name$i')),
          _feld(z.beziehung, 'Beziehung', 40, beispiel: 'z. B. Mutter', key: ValueKey('beziehung$i')),
          _feld(z.telefon, 'Telefonnummer', 30, art: TextInputType.phone, key: ValueKey('telefon$i')),
        ]));
  }

  Widget _kontakte(J d) => MCard(title: 'Meine Kontakte', children: [
        if (_zeilen.isEmpty) const Mut('Noch kein Kontakt erfasst.'),
        for (var i = 0; i < _zeilen.length; i++) _kontakt(i),
        if (_zeilen.length < notfallHoechstens) Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _laeuft ? null : _neu, child: const Text('+ Kontakt'))),
        if (_zeilen.isNotEmpty)
          CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _einverstanden,
              onChanged: _laeuft ? null : (v) => setState(() => _einverstanden = v == true),
              title: const Text('Die Personen wissen, dass ich sie angegeben habe')),
        if (_geaendert)
          Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                  onPressed: _laeuft || !_bereit
                      ? null
                      : () => _senden('notfall/speichern', {'kontakte': [for (final z in _zeilen) z.wert], 'einverstanden': _einverstanden}, 'Gespeichert.'),
                  child: const Text('Speichern'))),
        if (d['bestaetigt'] != null && !jb(d['unlesbar'])) ...[
          const SizedBox(height: 8),
          Mut('Zuletzt bestätigt am ${_tag(d['bestaetigt'])}. Einmal im Jahr fragen wir nach.'),
          if (!_geaendert)
            Align(
                alignment: Alignment.centerLeft,
                child: smallBtn('Stimmt noch', _laeuft ? null : () => _senden('notfall/bestaetigen', null, 'Danke, die Kontakte sind bestätigt.'), primary: jb(d['nachfragen']))),
        ],
      ]);

  Widget _abruf(J z) {
    final name = js(z['name']), org = js(z['organisation']);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: m.Text([
          _tagZeit(z['zeit']),
          name.isEmpty ? tr('Gelöschte Person') : name,
          tr(_gruende[z['grund']] ?? js(z['grund'])),
          if (org.isNotEmpty) org,
        ].join(' · ')));
  }

  Widget _wer(J d) {
    final l = jl(d['zugriffe']);
    return MCard(title: 'Wer sieht das?', children: [
      const Text(
          'In jeder deiner Organisationen: Personen mit dem Recht «Notfallkontakte einsehen» und, sofern die Organisation es erlaubt, die Einsatzleitung, solange du an ihrem laufenden Einsatz teilnimmst.'),
      const SizedBox(height: 6),
      const Mut('Jeder Abruf braucht einen Grund und wird gespeichert. Du erfährst davon, bei einem Abruf im Einsatz erst nach dessen Ende. Die Einträge bleiben 24 Monate.'),
      const Padding(padding: EdgeInsets.only(top: 12, bottom: 4), child: Text('Abrufe', style: TextStyle(fontWeight: FontWeight.bold))),
      if (l.isEmpty) const Mut('Bisher hat niemand deine Kontakte abgerufen.'),
      ...l.map(_abruf),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, meldung = _meldung;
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
                    const Mut('Wen sollen wir anrufen, wenn dir etwas passiert? Die Angabe ist freiwillig und gilt in allen deinen Organisationen.'),
                    if (_err != null) ...[
                      Text(_err!, style: const TextStyle(color: accRed)),
                      Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
                    ] else if (d == null)
                      const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                    if (d != null) ...[
                      if (jb(d['unlesbar']))
                        const Text('Deine Kontakte lassen sich nicht mehr entschlüsseln. Bitte erfasse sie neu.', style: TextStyle(color: accRed, fontWeight: FontWeight.bold)),
                      _kontakte(d),
                      _wer(d),
                    ],
                  ]))),
        ])));
  }
}

/// Darf die angemeldete Person die Notfallkontakte einer Einsatzkraft abrufen? Mit dem Recht dazu, sonst als Einsatzleitung, sofern die
/// Organisation es erlaubt. Massgebend prüft der Server; der Knopf fehlt nur, wo er sicher nichts nützt.
bool notfallAbrufbar(IncStore s, int? person) =>
    s.api.neu && !s.demo && s.funktion('org.notfallkontakte') && person != null && person != s.uid && s.inc != null && (s.can('ice') || (s.canManage && ji(s.me?['ice_lead']) != 0));

/// Knopf bei einer Einsatzkraft
Widget? notfallKnopf(BuildContext c, IncStore s, J p) {
  final id = ji(p['user_id']), inc = ji(s.inc?['id']);
  return !notfallAbrufbar(s, id) || inc == null
      ? null
      : smallBtn(_titel, () => showDialog<void>(context: c, builder: (_) => NotfallAbruf(s: s, person: id!, name: js(p['name']), inc: inc)));
}

/// Zuerst der Grund, dann die Kontakte zum Anrufen. Der Server speichert jeden Abruf und meldet ihn der Person.
class NotfallAbruf extends StatefulWidget {
  const NotfallAbruf({super.key, required this.s, required this.person, required this.name, required this.inc, this.uhr = DateTime.now});
  final IncStore s;
  final int person, inc;
  final String name;
  final DateTime Function() uhr;
  @override
  State<NotfallAbruf> createState() => _NotfallAbrufState();
}

class _NotfallAbrufState extends State<NotfallAbruf> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  late final AppLifecycleListener _leben;
  J? _d;
  DateTime? _bis;
  Timer? _uhr;
  bool _laeuft = false, _abgelaufen = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    // Im Hintergrund (z. B. während des Anrufs) stehen Zeitgeber still: bei der Rückkehr nachsehen
    _leben = AppLifecycleListener(onResume: _pruefen);
  }

  @override
  void dispose() {
    _uhr?.cancel();
    _leben.dispose();
    super.dispose();
  }

  void _pruefen() {
    final bis = _bis;
    if (bis == null || !mounted || widget.uhr().isBefore(bis)) return;
    _uhr?.cancel();
    setState(() => (_d = null, _bis = null, _abgelaufen = true));
  }

  Future<void> _abrufen(String grund) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _fehler = null));
    try {
      final d = await store.api.call('notfall/abruf', body: {'user_id': widget.person, 'inc': widget.inc, 'grund': grund});
      if (!mounted) return;
      setState(() => (_d = d, _bis = widget.uhr().add(notfallAusblenden)));
      _uhr = Timer(notfallAusblenden, _pruefen);
    } catch (e) {
      if (mounted) setState(() => _fehler = fehlerText(e));
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  // Name, Beziehung und Nummer werden nicht übersetzt (m.Text)
  Widget _kontakt(J k) {
    final tel = js(k['telefon']), bez = js(k['beziehung']);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            m.Text(bez.isEmpty ? js(k['name']) : '${js(k['name'])} · $bez', style: const TextStyle(fontWeight: FontWeight.bold)),
            m.Text(tel),
          ])),
          const SizedBox(width: 8),
          FilledButton(onPressed: () => telAnruf(store, tel), child: const Text('📞 Anrufen')),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return AlertDialog(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text(_titel), m.Text(widget.name, style: Theme.of(context).textTheme.titleMedium)]),
        scrollable: true,
        content: SizedBox(
            width: 420,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              if (_fehler != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_fehler!, style: const TextStyle(color: accRed, fontWeight: FontWeight.bold))),
              if (d != null) ...[
                ...jl(d['kontakte']).map(_kontakt),
                const SizedBox(height: 6),
                Mut(jb(d['nachEinsatz']) ? 'Die Person wird nach dem Einsatz über den Abruf informiert.' : 'Die Person wird über den Abruf informiert.', size: 12),
                const Mut('Die Kontakte werden nach 5 Minuten ausgeblendet.', size: 12),
              ] else if (_abgelaufen)
                const Mut('Die Kontakte wurden nach 5 Minuten ausgeblendet.')
              else ...[
                const Text('Grund angeben', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                for (final g in const ['verletzt', 'medizinisch', 'anderer'])
                  Padding(padding: const EdgeInsets.only(bottom: 6), child: OutlinedButton(onPressed: _laeuft ? null : () => _abrufen(g), child: Text(_gruende[g]!))),
                const Mut('Der Abruf wird mit deinem Namen gespeichert, und die Person wird informiert.', size: 12),
              ],
            ])),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schliessen'))]);
  }
}
