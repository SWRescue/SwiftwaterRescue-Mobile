// Beinahe-Unfall melden (nur neuer Server, nicht im Demo): Formular mit Fotos, ab Werk ohne Namen; mit dem Code später Stand, Rückfragen
// und Ergebnis ansehen; veröffentlichte Erkenntnisse lesen. Routen sicherheit/* der Brücke (Form der neuen API).
// Nichts davon protokollieren, vormerken oder auf dem Gerät ablegen, auch nicht ohne Netz: Zeit und Inhalt könnten verraten, wer gemeldet hat.
// MCard (ctx.dart) zeigt «buttons» unter «children»; die Reihenfolge der Argumente folgt der Anzeige.
// ignore_for_file: sort_child_properties_last
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart' show ApiError;
import '../i18n.dart';
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'schaden.dart' show istJpeg;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const meldungTitel = 'Beinahe-Unfall melden';

/// Höchstens so viele Fotos je Meldung
const meldungFotos = 3;

const _bereiche = {'einsatz': 'Einsatz', 'uebung': 'Übung', 'sicherungsdienst': 'Sicherungsdienst', 'material': 'Material', 'anderes': 'Anderes'};
const _schweren = {'gering': 'Gering', 'ernst': 'Ernst', 'lebensgefahr': 'Lebensgefahr'};
const _staende = {'neu': 'Neu', 'bearbeitung': 'In Bearbeitung', 'abgeschlossen': 'Abgeschlossen'};
const _monate = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];

String _monat(Object? iso) => switch (DateTime.tryParse(js(iso))) { null => '', final d => '${tr(_monate[d.month - 1])} ${d.year}' };
String _tag(Object? iso) => switch (DateTime.tryParse(js(iso))) { null => '', final d => '${d.day}.${d.month}.${d.year}' };

void meldungOeffnen(BuildContext c, IncStore s) => Navigator.of(c).push(MaterialPageRoute(builder: (_) => MeldungSeite(s: s)));

/// Gibt es das Melden auf diesem Konto?
bool meldungMoeglich(IncStore s) => s.api.neu && !s.demo && s.funktion('org.sicherheitsmeldungen');

/// Karte im Menü ohne Einsatz
Widget? meldungKarte(BuildContext c, IncStore s) => !meldungMoeglich(s)
    ? null
    : MCard(title: meldungTitel, buttons: [
        OutlinedButton(onPressed: () => meldungOeffnen(c, s), child: const Text('Melden oder nachsehen')),
      ], children: const [
        Mut('Etwas ging schief oder fast schief? Deine Meldung hilft, dass es nicht wieder passiert, auch ohne Namen.'),
      ]);

/// Was ein Alarm nicht verlieren darf: Er schliesst die Seite mitten in der Eingabe oder bevor der Code notiert ist.
class _Merker {
  const _Merker({required this.texte, required this.fotos, required this.ohneNamen, this.bereich, this.schwere, this.code});
  final List<String> texte;
  final List<Uint8List> fotos;
  final bool ohneNamen;
  final String? bereich, schwere, code;
}

class MeldungSeite extends StatefulWidget {
  const MeldungSeite({super.key, required this.s, this.fotoWaehlen});
  final IncStore s;

  /// Foto holen, null = abgebrochen; in Tests ersetzt
  final Future<Uint8List?> Function(ImageSource quelle)? fotoWaehlen;
  @override
  State<MeldungSeite> createState() => _MeldungSeiteState();
}

class _MeldungSeiteState extends State<MeldungSeite> with AlarmSchliesst {
  /// Nur im Arbeitsspeicher und nur nach einem Alarm
  static final _gemerkt = Expando<_Merker>();

  @override
  IncStore get store => widget.s;
  final _text = TextEditingController(), _vorschlag = TextEditingController(), _ort = TextEditingController(), _material = TextEditingController();
  final _eingabe = TextEditingController(), _antwort = TextEditingController();
  List<TextEditingController> get _felder => [_text, _vorschlag, _ort, _material];
  List<Uint8List> _fotos = [];
  String? _bereich, _schwere, _code;
  bool _ohneNamen = true, _laeuft = false;
  String? _fehler, _fehlerSuche, _fehlerErkenntnisse;

  /// Stand der eigenen Meldung und der Code dazu
  J? _stand;
  String _gezeigt = '';
  List<J>? _erkenntnisse;

  @override
  void initState() {
    super.initState();
    if (_gemerkt[store] case final x?) {
      _gemerkt[store] = null;
      for (final (i, t) in x.texte.indexed) {
        _felder[i].text = t;
      }
      _fotos = x.fotos;
      _bereich = x.bereich;
      _schwere = x.schwere;
      _ohneNamen = x.ohneNamen;
      _code = x.code;
    }
    unawaited(_erkenntnisseLaden());
  }

  @override
  void dispose() {
    if (store.alarm != null && (_code != null || _angefangen)) _merken();
    for (final c in [..._felder, _eingabe, _antwort]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _angefangen => _felder.any((c) => c.text.trim().isNotEmpty) || _fotos.isNotEmpty;
  bool get _bereit => _text.text.trim().isNotEmpty && _bereich != null && _schwere != null;

  void _merken() => _gemerkt[store] =
      _Merker(texte: [for (final c in _felder) c.text], fotos: _fotos, ohneNamen: _ohneNamen, bereich: _bereich, schwere: _schwere, code: _code);

  Future<void> _erkenntnisseLaden() async {
    if (_fehlerErkenntnisse != null) setState(() => _fehlerErkenntnisse = null);
    try {
      final d = jl((await store.api.call('sicherheit/erkenntnisse'))['data']);
      if (mounted) setState(() => _erkenntnisse = d);
    } catch (e) {
      if (mounted) setState(() => _fehlerErkenntnisse = fehlerText(e));
    }
  }

  static Future<Uint8List?> _aufnehmen(ImageSource quelle) async {
    final f = await ImagePicker().pickImage(source: quelle, maxWidth: 1600, maxHeight: 1600, imageQuality: 80, requestFullMetadata: false);
    if (f == null) return null;
    final b = await f.readAsBytes();
    // Die Auswahl legt eine eigene Kopie in den Zwischenspeicher der App; auch sie bleibt nicht liegen
    if (f.path.contains('/cache/') || f.path.contains('/tmp/')) {
      try {
        await File(f.path).delete();
      } catch (_) {}
    }
    return b;
  }

  Future<void> _foto(ImageSource quelle) async {
    try {
      final b = await (widget.fotoWaehlen ?? _aufnehmen)(quelle);
      if (b == null || !mounted) return;
      if (!istJpeg(b)) return hinweis(context, 'Nur JPEG-Fotos sind möglich.', fehler: true);
      setState(() => _fotos = [..._fotos, b]);
    } catch (_) {
      if (mounted) hinweis(context, 'Kein Zugriff auf Kamera oder Fotos.', fehler: true);
    }
  }

  String? _leer(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _melden() async {
    if (_laeuft || !_bereit) return;
    setState(() => (_laeuft = true, _fehler = null));
    try {
      final d = await store.api.call('sicherheit/melden', body: {
        'text': _text.text.trim(),
        'bereich': _bereich,
        'schwere': _schwere,
        'vorschlag': _leer(_vorschlag),
        'ort': _leer(_ort),
        'material': _leer(_material),
        'fotos': [for (final f in _fotos) base64Encode(f)],
        'mitNamen': !_ohneNamen,
      });
      _code = js(d['code']);
      // Der Alarm hat die Seite während des Sendens geschlossen: Der Code erscheint beim nächsten Öffnen
      if (!mounted) {
        _gemerkt[store] = _Merker(texte: const [], fotos: const [], ohneNamen: true, code: _code);
        return;
      }
      setState(() {
        for (final c in _felder) {
          c.clear();
        }
        _fotos = [];
        _bereich = _schwere = null;
        _ohneNamen = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _fehler = e is ApiError && e.status == 0
          ? 'Keine Antwort vom Server. Vielleicht ist die Meldung trotzdem angekommen, dann fehlt nur der Code.'
          : fehlerText(e));
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _abfragen(String route, J body, {bool antwort = false}) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _fehlerSuche = null));
    try {
      final d = await store.api.call(route, body: body);
      if (!mounted) return;
      setState(() {
        _stand = d;
        _gezeigt = js(body['code']);
        _eingabe.clear();
        if (antwort) _antwort.clear();
      });
      if (antwort) hinweis(context, 'Antwort gespeichert');
    } catch (e) {
      if (mounted) setState(() => _fehlerSuche = fehlerText(e));
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  void _andererCode() => setState(() {
        _stand = null;
        _gezeigt = '';
        _fehlerSuche = null;
        _antwort.clear();
      });

  Widget _feld(TextEditingController c, String label, int max, {int zeilen = 1, Key? key}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
          key: key,
          controller: c,
          maxLength: max,
          minLines: zeilen,
          maxLines: zeilen == 1 ? 1 : 8,
          enabled: !_laeuft,
          enableSuggestions: false, // der Inhalt gehört nicht ins Wörterbuch der Tastatur
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(labelText: trn(label), counterText: '', border: const OutlineInputBorder(), isDense: true, alignLabelWithHint: true),
          onChanged: (_) => setState(() {})));

  Widget _titel(String t) => Padding(padding: const EdgeInsets.only(top: 10, bottom: 4), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));

  Widget _wahl(Map<String, String> werte, String? wert, ValueChanged<String> set) => Wrap(spacing: 6, children: [
        for (final w in werte.entries) ChoiceChip(label: Text(w.value), selected: wert == w.key, onSelected: _laeuft ? null : (_) => setState(() => set(w.key))),
      ]);

  Widget _fehlerzeile(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(t, style: TextStyle(color: Theme.of(context).colorScheme.error)));

  Widget _kasten(Widget kind, {Color? rand, Color? flaeche}) => Material(
      color: flaeche ?? Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: rand == null ? BorderSide.none : BorderSide(color: rand)),
      child: Padding(padding: const EdgeInsets.all(12), child: kind));

  Widget _formular() => MCard(children: [
        const Mut('Etwas ging schief oder fast schief? Deine Meldung hilft, dass es nicht wieder passiert. Es geht nie um Schuld.'),
        const SizedBox(height: 6),
        _feld(_text, 'Was ist passiert?', 4000, zeilen: 4, key: const ValueKey('text')),
        _titel('Wobei?'),
        _wahl(_bereiche, _bereich, (v) => _bereich = v),
        _titel('Wie schlimm hätte es ausgehen können?'),
        _wahl(_schweren, _schwere, (v) => _schwere = v),
        const SizedBox(height: 6),
        _feld(_vorschlag, 'Was hätte geholfen? (freiwillig)', 4000, zeilen: 2, key: const ValueKey('vorschlag')),
        ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            maintainState: true,
            initiallyExpanded: _ort.text.isNotEmpty || _material.text.isNotEmpty || _fotos.isNotEmpty,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            title: const Text('Ort, Material und Fotos hinzufügen (freiwillig)'),
            children: [
              _feld(_ort, 'Ort', 200, key: const ValueKey('ort')),
              _feld(_material, 'Material', 200, key: const ValueKey('material')),
              if (_fotos.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final f in _fotos)
                        Stack(children: [
                          ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.memory(f, width: 100, height: 100, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox(width: 100, height: 100))),
                          Positioned(
                              right: 0,
                              child: IconButton.filled(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: trn('Entfernen'),
                                  onPressed: _laeuft ? null : () => setState(() => _fotos = [for (final x in _fotos) if (!identical(x, f)) x]),
                                  icon: const Icon(Icons.close))),
                        ]),
                    ])),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final (quelle, icon, text) in const [(ImageSource.camera, Icons.photo_camera, 'Foto aufnehmen'), (ImageSource.gallery, Icons.photo_library, 'Aus der Galerie')])
                  OutlinedButton.icon(onPressed: _laeuft || _fotos.length >= meldungFotos ? null : () => _foto(quelle), icon: Icon(icon), label: Text(text)),
              ]),
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Mut('Höchstens drei Fotos. Aufnahmeort, Zeit und Gerät entfernt der Server. Achte darauf, dass niemand erkennbar ist.')),
            ]),
        const SizedBox(height: 6),
        _kasten(
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _ohneNamen,
                  onChanged: _laeuft ? null : (v) => setState(() => _ohneNamen = v),
                  title: const Text('Ohne meinen Namen', style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(_ohneNamen
                      ? 'Gespeichert werden weder Konto noch Uhrzeit, nur der Monat. Du erhältst einen Code für Rückfragen.'
                      : 'Wer Sicherheitsmeldungen bearbeitet, sieht deinen Namen.')),
              if (_ohneNamen) const Mut('In einer kleinen Organisation kann der Inhalt verraten, wer es war. Lass Namen und verräterische Einzelheiten weg.'),
            ]),
            rand: Theme.of(context).colorScheme.primary),
        if (_fehler != null) _fehlerzeile(_fehler!),
        const SizedBox(height: 10),
        FilledButton(onPressed: _laeuft || !_bereit ? null : _melden, child: const Text('Melden')),
        const SizedBox(height: 8),
        const Mut('Ist jemand verletzt? Unfälle gehören zusätzlich zur Versicherung.'),
      ]);

  Widget _danke(String code) => MCard(title: 'Danke für deine Meldung', children: [
        const Text('Nur mit diesem Code kannst du später nachsehen, was daraus wurde, und Rückfragen beantworten.'),
        const SizedBox(height: 12),
        _kasten(
            FittedBox(
                child: SelectableText(code, key: const ValueKey('code'), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, letterSpacing: 1.5))),
            rand: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 12),
        const Mut('Der Code lässt sich nicht wiederherstellen. Die App speichert ihn nicht.'),
        const SizedBox(height: 12),
        OutlinedButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (mounted) hinweis(context, 'Code kopiert');
            },
            child: const Text('Code kopieren')),
        FilledButton(onPressed: () => setState(() => _code = null), child: const Text('Fertig')),
      ]);

  Widget _fortschritt(String stand) {
    final da = _staende.keys.toList().indexOf(stand), farben = Theme.of(context).colorScheme;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, name) in _staende.values.indexed) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
            flex: const [4, 6, 7][i],
            child: Semantics(
                selected: i == da,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(height: 5, decoration: BoxDecoration(color: i <= da ? okGreen : farben.outlineVariant, borderRadius: BorderRadius.circular(3))),
                  const SizedBox(height: 5),
                  Text(name, style: TextStyle(fontSize: 12, fontWeight: i == da ? FontWeight.bold : null, color: i == da ? null : farben.onSurfaceVariant)),
                ]))),
      ],
    ]);
  }

  Widget _nachricht(J n) {
    final eigene = jb(n['vonMeldenden']);
    return Align(
        alignment: eigene ? Alignment.centerRight : Alignment.centerLeft,
        child: FractionallySizedBox(
            widthFactor: .88,
            child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _kasten(
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Mut(eigene ? 'Deine Antwort' : tr('Rückfrage vom {0}').replaceAll('{0}', _tag(n['tag'])), size: 12),
                      const SizedBox(height: 2),
                      m.Text(js(n['text'])),
                    ]),
                    flaeche: eigene ? Theme.of(context).colorScheme.primaryContainer : null))));
  }

  Widget _deineMeldung(J d) {
    final stand = js(d['stand']), ergebnis = js(d['ergebnis']), nachrichten = jl(d['nachrichten']);
    return MCard(title: 'Deine Meldung', children: [
      _fortschritt(stand),
      const SizedBox(height: 12),
      if (ergebnis.isNotEmpty)
        _kasten(
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Ergebnis', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              m.Text(ergebnis),
            ]),
            rand: okGreen,
            flaeche: okGreen.withValues(alpha: .12))
      else if (stand == 'neu')
        const Mut('Noch hat niemand die Meldung bearbeitet. Sieh in ein paar Tagen wieder nach.'),
      _titel(tr('Gemeldet im {0}').replaceAll('{0}', _monat(d['monat']))),
      _kasten(m.Text(js(d['text']))),
      if (nachrichten.isNotEmpty) ...[_titel('Rückfragen'), for (final n in nachrichten) _nachricht(n)],
      if (stand != 'abgeschlossen') ...[
        const SizedBox(height: 6),
        _feld(_antwort, nachrichten.isEmpty ? 'Etwas ergänzen' : 'Antwort', 4000, zeilen: 3, key: const ValueKey('antwort')),
        const Mut('Für die Bearbeitenden ab dem nächsten Tag sichtbar, damit die Uhrzeit dich nicht verrät.'),
      ],
      if (_fehlerSuche != null) _fehlerzeile(_fehlerSuche!),
    ], buttons: [
      if (stand != 'abgeschlossen')
        FilledButton(
            onPressed: _laeuft || _antwort.text.trim().isEmpty ? null : () => _abfragen('sicherheit/antworten', {'code': _gezeigt, 'text': _antwort.text.trim()}, antwort: true),
            child: const Text('Senden')),
      OutlinedButton(onPressed: _laeuft ? null : _andererCode, child: const Text('Anderen Code eingeben')),
    ]);
  }

  void _nachsehen() {
    final code = _eingabe.text.trim();
    if (code.isNotEmpty) unawaited(_abfragen('sicherheit/nachsehen', {'code': code}));
  }

  Widget _schonGemeldet() => MCard(title: 'Schon gemeldet?', children: [
        const Mut('Mit deinem Code siehst du, was aus der Meldung wurde.'),
        const SizedBox(height: 8),
        TextField(
            key: const ValueKey('codeeingabe'),
            controller: _eingabe,
            maxLength: 40,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(fontSize: 16, letterSpacing: 1),
            decoration: InputDecoration(labelText: trn('Code'), hintText: 'XXXX-XXXX-XXXX', counterText: '', border: const OutlineInputBorder(), isDense: true),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _nachsehen()),
        if (_fehlerSuche != null) _fehlerzeile(_fehlerSuche!),
      ], buttons: [
        FilledButton.tonal(onPressed: _laeuft || _eingabe.text.trim().isEmpty ? null : _nachsehen, child: const Text('Nachsehen')),
      ]);

  Widget _gelernt() => MCard(title: 'Gelernt aus Meldungen', children: [
        if (_erkenntnisse case final l?) ...[
          if (l.isEmpty) const Mut('Noch keine Erkenntnisse.'),
          for (final e in l)
            ExpansionTile(
                key: PageStorageKey(js(e['id'])),
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                title: m.Text(js(e['titel']), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: m.Text(_monat(e['veroeffentlicht'])),
                children: [Padding(padding: const EdgeInsets.only(bottom: 10), child: m.Text(js(e['text'])))]),
        ] else if (_fehlerErkenntnisse == null)
          const Center(child: CircularProgressIndicator()),
        if (_fehlerErkenntnisse != null) _fehlerzeile(_fehlerErkenntnisse!),
      ], buttons: [
        if (_fehlerErkenntnisse != null) OutlinedButton(onPressed: _erkenntnisseLaden, child: const Text('Nochmals versuchen')),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text(meldungTitel)),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(12), children: [
        if (_code case final c?)
          _danke(c)
        else ...[
          if (_stand == null) _formular(),
          if (_stand case final d?) _deineMeldung(d) else _schonGemeldet(),
          _gelernt(),
        ],
      ])));
}
