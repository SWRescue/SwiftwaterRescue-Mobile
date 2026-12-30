// Blatt zu einem Kartenelement (SWRescue/SwiftwaterRescue#344), im gleichen Aufbau wie das Popup der Web-App: Farbstreifen, Kopf mit
// Symbol, Kennzeichen, Warnhinweis, Kennzahlen, Angaben, Weiterführendes, höchstens drei Knöpfe und «⋯», Fuss mit Koordinaten.
// Was fehlt, fällt weg.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'store.dart';
import 'util.dart';

/// Aktion eines Kartenelements. [gefahr]: steht unter «⋯» und braucht einen zweiten Tipp.
class BlattAktion {
  const BlattAktion(this.text, this.tun, {this.icon, this.gefahr = false});
  final String text;
  final VoidCallback tun;
  final IconData? icon;
  final bool gefahr;
}

/// Beschreibung eines Kartenelements
class Blatt {
  const Blatt(
      {required this.titel,
      this.art = '',
      this.farbe,
      this.zeichen,
      this.chips = const [],
      this.warnung = '',
      this.werte = const [],
      this.angaben = const [],
      this.texte = const [],
      this.weiteres,
      this.haupt,
      this.aktionen = const [],
      this.knoepfe = const [],
      this.lat,
      this.lon,
      this.navName,
      this.navigieren = true,
      this.stand = ''});
  final String titel, art, warnung, stand;
  final Color? farbe;

  /// Dasselbe Symbol wie auf der Karte
  final Widget? zeichen;
  final List<(String, Color?)> chips;

  /// Kennzahlen: Wert und Bezeichnung
  final List<(String, String)> werte;

  /// Bezeichnung und Wert; leere Werte fallen weg
  final List<(String, String)> angaben;
  final List<String> texte;
  final List<Widget> Function(BuildContext)? weiteres;

  /// Hervorgehobene Aktion statt «Navigieren»
  final BlattAktion? haupt;
  final List<BlattAktion> aktionen;

  /// Fertige Knöpfe mit eigenem Zustand (z. B. Status und Wasserzeit einer Person)
  final List<Widget> knoepfe;
  final double? lat, lon;
  final String? navName;
  final bool navigieren;

  LatLng? get punkt => lat == null || lon == null ? null : LatLng(lat!, lon!);
}

/// Karte, die ein Element über dem Blatt sichtbar macht
abstract interface class BlattKarte {
  void freistellen(LatLng p);
}

/// Schild als Symbol im Kopf eines Blatts
Widget blattSchild(String text, Color farbe, {bool rund = false}) => Container(
    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
    padding: const EdgeInsets.symmetric(horizontal: 6),
    alignment: Alignment.center,
    decoration: BoxDecoration(color: farbe, borderRadius: BorderRadius.circular(rund ? 18 : 8), border: Border.all(color: Colors.white, width: 2)),
    child: Text(text, maxLines: 1, style: TextStyle(color: fgOn(farbe), fontWeight: FontWeight.bold, fontSize: 13)));

/// Zeigt das Blatt von unten. [bau] läuft bei jeder Aktualisierung neu; null: Das Element gibt es nicht mehr, das Blatt sagt es.
Future<void> blattZeigen(BuildContext context, IncStore s, Blatt? Function() bau, {Object? karte}) async {
  final erst = bau();
  if (erst == null) return;
  if (erst.punkt case final p? when karte is BlattKarte) karte.freistellen(p);
  await showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      clipBehavior: Clip.antiAlias,
      isScrollControlled: true,
      // die Karte mit dem gewählten Element bleibt über dem Blatt erkennbar
      barrierColor: Colors.black26,
      builder: (c) => ListenableBuilder(
          listenable: s,
          builder: (c, _) {
            final hoch = MediaQuery.orientationOf(c) == Orientation.portrait;
            return ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * (hoch ? .6 : .85)),
                child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                        child: BlattInhalt(s, bau() ?? erst, weg: bau() == null, schliessen: () => Navigator.pop(c), vorAktion: () => Navigator.pop(c)))));
          }));
}

/// Inhalt eines Blatts, auch in der mitfahrenden Personeninfo ([kompakt]: ohne Farbstreifen und ✕, die setzt die Umgebung).
class BlattInhalt extends StatefulWidget {
  const BlattInhalt(this.s, this.blatt, {super.key, this.weg = false, this.kompakt = false, this.schliessen, this.vorAktion});
  final IncStore s;
  final Blatt blatt;
  final bool weg, kompakt;
  final VoidCallback? schliessen;

  /// Läuft vor jeder Aktion, z. B. Blatt schliessen
  final VoidCallback? vorAktion;
  @override
  State<BlattInhalt> createState() => _BlattInhaltState();
}

class _BlattInhaltState extends State<BlattInhalt> {
  bool _mehr = false;

  /// Text der Aktion, die auf den zweiten Tipp wartet, und ab wann er zählt
  String? _sicher;
  DateTime _ab = DateTime(0);

  void _tun(BlattAktion a) {
    if (a.gefahr && _sicher != a.text) {
      // Doppeltipp zählt nicht als Bestätigung
      setState(() {
        _sicher = a.text;
        _ab = DateTime.now().add(const Duration(milliseconds: 400));
      });
      return;
    }
    if (a.gefahr && DateTime.now().isBefore(_ab)) return;
    widget.vorAktion?.call();
    a.tun();
  }

  Widget _knopf(BlattAktion a, bool haupt) {
    final text = Text(a.text), icon = a.icon == null ? null : Icon(a.icon, size: 18);
    const min = Size(48, 48), rand = EdgeInsets.symmetric(horizontal: 14);
    return haupt
        ? FilledButton.icon(onPressed: () => _tun(a), icon: icon, style: FilledButton.styleFrom(minimumSize: min, padding: rand), label: text)
        : OutlinedButton.icon(onPressed: () => _tun(a), icon: icon, style: OutlinedButton.styleFrom(minimumSize: min, padding: rand), label: text);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.blatt, s = widget.s, t = Theme.of(context), leise = t.colorScheme.onSurfaceVariant;
    final koord = b.punkt == null ? '' : s.fc(b.lat, b.lon);
    final alle = [
      ?b.haupt,
      if (b.navigieren && b.punkt != null && s.feat('nav')) BlattAktion('Navigieren', () => navGo(s, b.lat!, b.lon!, b.navName ?? b.titel), icon: Icons.navigation_outlined),
      ...b.aktionen,
    ];
    final offen = alle.where((a) => !a.gefahr).take(3).toList(), rest = alle.where((a) => !offen.contains(a)).toList();
    const orange = Color(0xFFE07B00);
    final angaben = b.angaben.where((a) => a.$2.isNotEmpty).toList();
    final inhalt = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (b.zeichen != null) Padding(padding: const EdgeInsets.only(right: 10), child: b.zeichen),
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(b.titel, style: (widget.kompakt ? t.textTheme.titleSmall : t.textTheme.titleMedium)?.copyWith(fontWeight: FontWeight.bold)),
          if (b.art.isNotEmpty) Mut(b.art),
        ])),
        if (widget.schliessen != null) IconButton(tooltip: trn('Schliessen'), icon: const Icon(Icons.close), onPressed: widget.schliessen),
      ]),
      if (widget.weg)
        Padding(
            key: const Key('blatt-weg'),
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: const Text('Nicht mehr vorhanden', style: TextStyle(fontWeight: FontWeight.w600)))
      else ...[
        if (b.chips.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final (text, farbe) in b.chips)
                  Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), border: Border.all(color: t.colorScheme.outlineVariant)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (farbe != null) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.circle, size: 10, color: farbe)),
                        Flexible(child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                      ])),
              ])),
        if (b.warnung.isNotEmpty)
          Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: orange.withValues(alpha: .12), border: Border.all(color: orange), borderRadius: BorderRadius.circular(8)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.warning_amber, size: 20, color: orange),
                const SizedBox(width: 8),
                Expanded(child: Text(b.warnung, style: const TextStyle(fontWeight: FontWeight.w600))),
              ])),
        if (b.werte.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LayoutBuilder(builder: (_, m) {
                // höchstens drei nebeneinander, vier als 2 × 2
                final n = b.werte.length, spalten = n == 4 ? 2 : n.clamp(1, 3);
                return Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (wert, name) in b.werte)
                    Container(
                        width: ((m.maxWidth - 8 * (spalten - 1)) / spalten).floorToDouble(),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(wert, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                          Mut(name, size: 12),
                        ])),
                ]);
              })),
        for (final z in b.texte.where((z) => z.isNotEmpty)) Padding(padding: const EdgeInsets.only(top: 6), child: Text(z)),
        if (angaben.isNotEmpty) const SizedBox(height: 6),
        for (final (name, wert) in angaben)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 2, child: Mut(name)),
                const SizedBox(width: 8),
                Expanded(flex: 3, child: Text(wert)),
              ])),
        ...?b.weiteres?.call(context),
        if (alle.isNotEmpty || b.knoepfe.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final a in offen) _knopf(a, identical(a, offen.first)),
                ...b.knoepfe,
                if (rest.isNotEmpty)
                  IconButton.outlined(
                      key: const Key('blatt-mehr'),
                      tooltip: trn('Weitere Aktionen'),
                      isSelected: _mehr,
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      icon: const Icon(Icons.more_horiz),
                      onPressed: () => setState(() {
                            _mehr = !_mehr;
                            _sicher = null;
                          })),
              ])),
        if (_mehr)
          for (final a in rest)
            ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: 48,
                leading: Icon(a.icon ?? (a.gefahr ? Icons.delete_outline : Icons.chevron_right), color: a.gefahr ? t.colorScheme.error : null),
                title: Text(_sicher == a.text ? '${tr(a.text)} – ${tr('zum Bestätigen nochmals tippen')}' : a.text, style: TextStyle(color: a.gefahr ? t.colorScheme.error : null)),
                onTap: () => _tun(a)),
        if (koord.isNotEmpty || b.stand.isNotEmpty)
          Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (koord.isNotEmpty)
              TextButton.icon(
                  key: const Key('blatt-koordinaten'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48), foregroundColor: leise),
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(koord),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: koord));
                    s.toast('Koordinaten kopiert');
                  }),
            if (b.stand.isNotEmpty) Mut(b.stand, size: 12),
          ]),
      ],
    ]);
    if (widget.kompakt) return inhalt;
    return Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: b.farbe ?? t.colorScheme.primary, width: 5))),
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: inhalt);
  }
}
