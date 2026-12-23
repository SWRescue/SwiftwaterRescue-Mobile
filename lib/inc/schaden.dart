// Schaden oder Mangel an einem Fahrzeug melden (nur neuer Server), mit Fotos aus Kamera oder Galerie. Ohne Netz warten Meldung und Fotos
// verschlüsselt auf dem Gerät (Fahrtenpuffer in ../fahrten.dart). Den Aufnahmeort entfernt der Server aus den Fotos.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../fahrten.dart';
import '../i18n.dart';
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'mein_material.dart' show matIso, matZeit;
import 'util.dart';

/// Der Server nimmt nur JPEG
bool istJpeg(List<int> b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

/// Zeitpunkt in der Vergangenheit wählen (Datum, dann Uhrzeit)
Future<DateTime?> vergangenheitWaehlen(BuildContext c, DateTime init) async {
  final jetzt = DateTime.now(), erster = DateTime(jetzt.year - 3, jetzt.month, jetzt.day);
  final d = await showDatePicker(context: c, initialDate: init.isBefore(erster) ? erster : (init.isAfter(jetzt) ? jetzt : init), firstDate: erster, lastDate: jetzt);
  if (d == null || !c.mounted) return null;
  final t = await showTimePicker(context: c, initialTime: TimeOfDay.fromDateTime(init));
  return t == null ? null : DateTime(d.year, d.month, d.day, t.hour, t.minute);
}

/// Auswahl des Fahrzeugs; ohne [onChanged] nur Anzeige
class FahrzeugFeld extends StatelessWidget {
  const FahrzeugFeld({super.key, required this.fahrzeuge, required this.wert, required this.onChanged, this.ohne = false});
  final List<J> fahrzeuge;
  final String? wert;
  final ValueChanged<String?>? onChanged;

  /// Auch «kein Fahrzeug» anbieten
  final bool ohne;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DropdownButtonFormField<String?>(
          initialValue: fahrzeuge.any((f) => f['id'] == wert) ? wert : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: trn('Fahrzeug'), border: const OutlineInputBorder(), isDense: true),
          items: [
            for (final f in fahrzeuge) DropdownMenuItem(value: js(f['id']), child: m.Text(js(f['name']), style: const TextStyle(fontSize: 16))),
            if (ohne) const DropdownMenuItem(value: null, child: Text('Kein Fahrzeug', style: TextStyle(fontSize: 16))),
          ],
          onChanged: onChanged));
}

/// Formular; gibt true (gemeldet) oder false (wartet auf Netz) zurück, null beim Abbrechen
class SchadenSeite extends StatefulWidget {
  const SchadenSeite({super.key, required this.api, required this.puffer, required this.fahrzeuge, this.fahrzeugId, this.fahrtId});
  final Api api;
  final Fahrtenpuffer puffer;
  final List<J> fahrzeuge;
  final String? fahrzeugId, fahrtId;
  @override
  State<SchadenSeite> createState() => _SchadenSeiteState();
}

class _SchadenSeiteState extends State<SchadenSeite> {
  late String? _fahrzeugId = widget.fahrzeugId ?? widget.fahrzeuge.firstOrNull?['id'] as String?;
  final _text = TextEditingController(), _bauteil = TextEditingController(), _gegenstand = TextEditingController();
  final _hergang = TextEditingController(), _dritte = TextEditingController();
  final _fotos = <Uint8List>[];
  String _art = 'mangel';
  String? _fahrbar, _verursacher, _fehler;
  DateTime? _zeitpunkt;
  bool _relevant = false, _beteiligt = false, _busy = false;

  /// Angelegt, aber ein Foto fehlt noch: Der nächste Versuch meldet nicht doppelt
  PufferEintrag? _eintrag;

  @override
  void dispose() {
    for (final c in [_text, _bauteil, _gegenstand, _hergang, _dritte]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _foto(ImageSource quelle) async {
    try {
      final f = await ImagePicker().pickImage(source: quelle, maxWidth: 1600, maxHeight: 1600, imageQuality: 80, requestFullMetadata: false);
      if (f == null) return;
      final b = await f.readAsBytes();
      if (!mounted) return;
      if (!istJpeg(b)) return hinweis(context, 'Nur JPEG-Fotos sind möglich.', fehler: true);
      setState(() => _fotos.add(b));
    } catch (_) {
      if (mounted) hinweis(context, 'Kein Zugriff auf Kamera oder Fotos.', fehler: true);
    }
  }

  String? _leer(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _melden() async {
    if (_text.text.trim().isEmpty) return setState(() => _fehler = 'Beschreibe kurz, was passiert ist.');
    setState(() => (_busy = true, _fehler = null));
    final mangel = _art == 'mangel';
    final body = <String, dynamic>{
      'fahrzeugId': _fahrzeugId,
      'text': _text.text.trim(),
      'art': _art,
      'einsatzrelevant': _relevant,
      'verursacher': mangel ? null : _verursacher,
      'bauteil': _leer(_bauteil),
      'hergang': mangel ? null : _leer(_hergang),
      'zeitpunkt': mangel || _zeitpunkt == null ? null : matIso(_zeitpunkt!),
      'fahrbar': _fahrzeugId == null ? null : _fahrbar,
      'dritte': _beteiligt ? _leer(_dritte) : null,
      'fahrtId': widget.fahrtId,
      'einsatzId': null,
      'gegenstand': _fahrzeugId == null ? _leer(_gegenstand) : null,
      'gegenstandId': null,
    };
    final e = _eintrag?.schadenId != null
        ? _eintrag!
        : PufferEintrag('schaden', body, DateTime.now().millisecondsSinceEpoch, titel: js(widget.fahrzeuge.where((f) => f['id'] == _fahrzeugId).firstOrNull?['name']));
    _eintrag = e;
    try {
      final da = await widget.puffer.absenden(widget.api, e, fotos: [for (final f in _fotos) base64Encode(f)]);
      if (mounted) Navigator.pop(context, da);
    } catch (x) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _fehler = e.schadenId != null ? 'Der Schaden ist gemeldet, aber ein Foto ist nicht angekommen. Versuche es nochmals oder entferne das Foto.' : fehlerText(x);
      });
    }
  }

  Widget _feld(TextEditingController c, String label, int max, {int zeilen = 1, String? hint, String? hilfe}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
          controller: c,
          maxLength: max,
          minLines: zeilen,
          maxLines: zeilen == 1 ? 1 : 6,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(
              labelText: trn(label), hintText: trn(hint), helperText: trn(hilfe), helperMaxLines: 3, counterText: '', border: const OutlineInputBorder(), isDense: true)));

  Widget _wahl(Map<String, String> werte, String? wert, ValueChanged<String> set) =>
      Wrap(spacing: 6, children: [for (final w in werte.entries) ChoiceChip(label: Text(w.value), selected: wert == w.key, onSelected: (_) => setState(() => set(w.key)))]);

  Widget _titel(String t) => Padding(padding: const EdgeInsets.only(top: 8, bottom: 2), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Schaden melden')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        FahrzeugFeld(fahrzeuge: widget.fahrzeuge, wert: _fahrzeugId, ohne: true, onChanged: (v) => setState(() => _fahrzeugId = v)),
        if (_fahrzeugId == null) _feld(_gegenstand, 'Gegenstand', 100),
        if (_fotos.isNotEmpty)
          SizedBox(
              height: 110,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final f in _fotos)
                  Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Stack(children: [
                        ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(f, width: 140, height: 110, fit: BoxFit.cover, gaplessPlayback: true)),
                        Positioned(
                            right: 0,
                            child: IconButton.filled(visualDensity: VisualDensity.compact, onPressed: _busy ? null : () => setState(() => _fotos.remove(f)), icon: const Icon(Icons.close), tooltip: trn('Entfernen'))),
                      ])),
              ])),
        Wrap(spacing: 8, runSpacing: 6, children: [
          OutlinedButton.icon(onPressed: _busy || _fotos.length >= 20 ? null : () => _foto(ImageSource.camera), icon: const Icon(Icons.photo_camera), label: const Text('Foto aufnehmen')),
          OutlinedButton.icon(onPressed: _busy || _fotos.length >= 20 ? null : () => _foto(ImageSource.gallery), icon: const Icon(Icons.photo_library), label: const Text('Aus der Galerie')),
        ]),
        _feld(_text, 'Was ist passiert?', 500, zeilen: 3),
        if (_fahrzeugId != null) ...[
          _titel('Kann man noch fahren?'),
          _wahl(schadenFahrbar, _fahrbar, (v) {
            _fahrbar = v;
            if (v != 'ja') _relevant = true; // betrifft den Einsatz immer
          }),
          if (_fahrbar == 'nein') const Text('«Nein» kann das Fahrzeug sofort sperren. Die Verantwortlichen erhalten eine Meldung.', style: TextStyle(color: accRed)),
        ],
        _titel('Art'),
        _wahl(schadenArten, _art, (v) => _art = v),
        _feld(_bauteil, 'Bauteil', 60, hint: 'z. B. Stossstange hinten'),
        CheckboxListTile(
            contentPadding: EdgeInsets.zero, value: _relevant, onChanged: (v) => setState(() => _relevant = v == true), title: const Text('Einsatzrelevant: im Einsatz beim Fahrzeug zeigen')),
        if (_art != 'mangel') ...[
          _titel('Zeitpunkt'),
          Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                  onPressed: () async {
                    final d = await vergangenheitWaehlen(context, _zeitpunkt ?? DateTime.now());
                    if (d != null && mounted) setState(() => _zeitpunkt = d);
                  },
                  icon: const Icon(Icons.edit_calendar),
                  label: m.Text(_zeitpunkt == null ? tr('Zeitpunkt wählen') : matZeit(matIso(_zeitpunkt!))))),
          _titel('Verursacht durch'),
          _wahl(schadenVerursacher, _verursacher, (v) => _verursacher = _verursacher == v ? null : v),
          _feld(_hergang, 'Hergang', 2000, zeilen: 3),
        ],
        CheckboxListTile(
            contentPadding: EdgeInsets.zero, value: _beteiligt, onChanged: (v) => setState(() => _beteiligt = v == true), title: const Text('Andere Personen oder Fahrzeuge beteiligt')),
        if (_beteiligt) _feld(_dritte, 'Beteiligte', 1000, zeilen: 3, hilfe: 'Name, Kontakt, Kontrollschild, Versicherung. Das sehen nur du und die Verantwortlichen.'),
        if (_fehler != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_fehler!, style: const TextStyle(color: accRed, fontSize: 16))),
        const SizedBox(height: 8),
        FilledButton(onPressed: _busy ? null : _melden, child: const Text('Schaden melden')),
      ]));
}
