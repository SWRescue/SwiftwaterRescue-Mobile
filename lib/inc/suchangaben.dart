// Suchqualität (SWRescue/SwiftwaterRescue#215), Anzeige: freiwillige Angaben beim Erledigen eines Auftrags, Legende der Stufen auf der Karte und
// Stufen im Info-Blatt eines Abschnitts. Rechnung: suchqualitaet.dart, Zustand: store_swept.dart.
// Die Namen der Stufen bestimmt die Organisation: Sie stehen hier unübersetzt, darum das Text von Flutter und tr() von Hand.
import 'package:flutter/material.dart';

import '../i18n.dart' show tr;
import 'ctx.dart' show Mut;
import 'suchqualitaet.dart';
import 'swept.dart';
import 'util.dart';

const _sichtName = {'gut': 'Sicht: gut', 'mittel': 'Sicht: mittel', 'schlecht': 'Sicht: schlecht'};
const _methodeName = {'fuss': 'Methode: zu Fuss', 'boot': 'Methode: Boot', 'wasser': 'Methode: im Wasser', 'drohne': 'Methode: Drohne'};
const _tempoName = {'langsam': 'Tempo: langsam', 'normal': 'Tempo: normal', 'schnell': 'Tempo: schnell'};

/// Wort ohne das Feld davor. Das Wörterbuch kennt «Sicht: gut», weil «gut» allein je nach Zusammenhang anders heisst («Visibilité : bonne»).
String _wort(String? name) => name == null ? '' : tr(name).split(':').last.trim();

/// Angaben als Zeile, z. B. «Sicht gut · zu Fuss · Tempo langsam»
String suchangabenText(Suchangaben a) => [
      if (_sichtName[a.sicht] case final n?) '${tr('Sicht')} ${_wort(n)}',
      if (_methodeName[a.methode] case final n?) _wort(n),
      if (_tempoName[a.tempo] case final n?) '${tr('Tempo')} ${_wort(n)}',
      if (a.eingeschraenkt) tr('Stellen nicht einsehbar'),
    ].join(' · ');

/// Drei Tipps und ein Häkchen, alles freiwillig. Das Tempo schlägt die eigene Spur vor; wer selbst wählt, übersteuert den Vorschlag.
class SuchangabenFeld extends StatefulWidget {
  const SuchangabenFeld({super.key, this.ms, this.grenzen = const [], required this.onChanged});

  /// Tempo der eigenen Spur in m/s; null, wenn sie nicht reicht
  final double? ms;
  final List<Tempogrenze> grenzen;

  /// Angaben oder null, solange nichts gewählt ist
  final ValueChanged<Suchangaben?> onChanged;
  @override
  State<SuchangabenFeld> createState() => _SuchangabenFeldState();
}

class _SuchangabenFeldState extends State<SuchangabenFeld> {
  String? _sicht, _methode, _tempoHand;
  bool _tempoGewaehlt = false, _eingeschraenkt = false;

  String? get _tempo => _tempoGewaehlt ? _tempoHand : (widget.ms == null ? null : tempoStufe(widget.grenzen, _methode, widget.ms!));

  void _setzen(VoidCallback f) {
    setState(f);
    final a = Suchangaben(methode: _methode, sicht: _sicht, tempo: _tempo, eingeschraenkt: _eingeschraenkt);
    widget.onChanged(a.leer ? null : a);
  }

  /// Nochmals tippen nimmt die Angabe zurück.
  Widget _wahl(String feld, Map<String, String> namen, String? wert, ValueChanged<String?> setzen) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr(feld), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        Wrap(spacing: 6, children: [
          for (final e in namen.entries)
            ChoiceChip(
                key: Key('suche-${feld.toLowerCase()}-${e.key}'),
                label: Text(_wort(e.value), semanticsLabel: tr(e.value)),
                selected: wert == e.key,
                onSelected: (v) => _setzen(() => setzen(v ? e.key : null))),
        ]),
      ]));

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const Mut('Drei Tipps, alles freiwillig. Ohne Angabe gilt der vorsichtige Wert.', size: 12),
        _wahl('Sicht', _sichtName, _sicht, (v) => _sicht = v),
        _wahl('Methode', _methodeName, _methode, (v) => _methode = v),
        _wahl('Tempo', _tempoName, _tempo, (v) {
          _tempoGewaehlt = true;
          _tempoHand = v;
        }),
        if (widget.ms case final v?) Mut('aus der Spur: ${(v * 3.6).toStringAsFixed(1)} km/h', size: 12),
        CheckboxListTile(
            key: const Key('suche-eingeschraenkt'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _eingeschraenkt,
            onChanged: (v) => _setzen(() => _eingeschraenkt = v == true),
            title: Text(tr('Stellen nicht einsehbar')),
            subtitle: Text(tr('z. B. Gebüsch oder Unterspülung'))),
      ]);
}

const _vorbehalt = 'Richtwerte zum Vergleichen der Abschnitte, keine Garantie. Ein hoher Wert heisst nicht, dass niemand dort ist.';
const _unbestaetigt = 'Werte nicht bestätigt';

Widget _punkt(Color? c) => Container(
    width: 16,
    height: 10,
    decoration: BoxDecoration(color: c ?? const Color(0xFF8A8F98).withValues(alpha: .4), border: Border.all(color: Colors.white70), borderRadius: BorderRadius.circular(3)));

/// Farbe einer Stufe
Color stufenfarbe(Suchstufe s) => hexColor(s.farbe);

/// Legende auf der Karte, sobald sie nach Stufen färbt: Name neben der Farbe, Hinweis bei unbestätigten Werten. Antippen zeigt den Vorbehalt.
class StufenLegende extends StatefulWidget {
  const StufenLegende({super.key, required this.b});
  final Suchbewertung b;
  @override
  State<StufenLegende> createState() => _StufenLegendeState();
}

class _StufenLegendeState extends State<StufenLegende> {
  bool _offen = false;

  @override
  Widget build(BuildContext context) {
    const stil = TextStyle(color: Colors.white, fontSize: 12);
    Widget zeile(Color? c, String name) => Row(mainAxisSize: MainAxisSize.min, children: [_punkt(c), const SizedBox(width: 4), Flexible(child: Text(name, style: stil))]);
    return GestureDetector(
        onTap: () => setState(() => _offen = !_offen),
        child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(10)),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (!widget.b.bestaetigt) Text('⚠ ${tr(_unbestaetigt)}', style: stil.copyWith(fontWeight: FontWeight.w600, color: const Color(0xFFFFD23F))),
              Wrap(spacing: 10, runSpacing: 2, children: [
                for (final s in widget.b.stufen) zeile(stufenfarbe(s), s.name),
                zeile(null, tr('noch nicht abgesucht')),
              ]),
              if (_offen) Padding(padding: const EdgeInsets.only(top: 4), child: Text(tr(_vorbehalt), style: stil)),
            ])));
  }
}

/// Stufen eines Abschnitts je Uferseite für das Info-Blatt; Seiten ohne Durchgang fehlen
List<Widget> stufenJeSeite(Suchbewertung b, Map<String, Suchqualitaet> q) => [
      const SizedBox(height: 8),
      Text(tr('Suchqualität'), style: const TextStyle(fontWeight: FontWeight.w600)),
      if (!b.bestaetigt) Text('⚠ ${tr(_unbestaetigt)}', style: const TextStyle(fontWeight: FontWeight.w600)),
      for (final u in swSides)
        if (q[u]?.stufe case final i?)
          Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(children: [
                _punkt(stufenfarbe(b.stufen[i])),
                const SizedBox(width: 6),
                Expanded(
                    child: Text.rich(TextSpan(children: [
                  TextSpan(text: '${tr(swSideName[u]!)}: '),
                  TextSpan(text: b.stufen[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: ' · ${tr('Durchgänge: ${q[u]!.durchgaenge.length}')}'),
                ]))),
              ])),
      const Padding(padding: EdgeInsets.only(top: 4), child: Mut(_vorbehalt, size: 12)),
    ];
