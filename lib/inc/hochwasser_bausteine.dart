// Gemeinsame Bausteine der Fenster «Einsatzstellen» und «Hochwasser» (SWRescue/SwiftwaterRescue#248): Zeilen mit Farbband, grosse Tasten
// für nasse Handschuhe, Auswahl als Chips, Zähler und Hinweise.
import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'util.dart';

/// Zeile einer noch nicht gesendeten Meldung
const hwWartetText = 'Kein Netz: wird gesendet, sobald die Verbindung zurück ist.';

/// Fehler unter einem Zahlenfeld
String erlaubtText(int von, int bis) => 'Erlaubt: $von bis $bis';

/// Kasten mit Farbband links; mit [onTap] antippbar, mit [dran] hervorgehoben
class HwZeile extends StatelessWidget {
  const HwZeile({super.key, required this.farbe, required this.children, this.onTap, this.dran = false});
  final String farbe;
  final List<Widget> children;
  final VoidCallback? onTap;
  final bool dran;
  @override
  Widget build(BuildContext context) => Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: dran ? BorderSide(color: hexColor(farbe), width: 2) : BorderSide.none),
      child: InkWell(
          onTap: onTap,
          child: Container(
              constraints: BoxConstraints(minHeight: onTap == null ? 0 : 48),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: hexColor(farbe), width: 7))),
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children))));
}

/// Kopf einer Zeile: Titel und rechts eine Marke
class HwKopf extends StatelessWidget {
  const HwKopf(this.titel, this.marke, {super.key, this.farbe, this.gross = false});
  final String titel, marke;
  final String? farbe;
  final bool gross;
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(titel, style: TextStyle(fontWeight: FontWeight.bold, fontSize: gross ? 18 : 15))),
        if (marke.isNotEmpty) ...[const SizedBox(width: 8), HwMarke(marke, farbe: farbe)],
      ]);
}

/// Kurzes Kennzeichen: gefüllt mit [farbe], sonst nur umrandet
class HwMarke extends StatelessWidget {
  const HwMarke(this.text, {super.key, this.farbe});
  final String text;
  final String? farbe;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
          color: farbe == null ? null : hexColor(farbe),
          border: farbe == null ? Border.all(color: Theme.of(context).colorScheme.outline) : null,
          borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(color: farbe == null ? null : Colors.white, fontSize: 12, fontWeight: FontWeight.w600)));
}

/// Hinweis mit Farbband; [rot] für alles, was sofort zu beachten ist
class HwHinweis extends StatelessWidget {
  const HwHinweis({super.key, required this.children, this.rot = false});
  final List<Widget> children;
  final bool rot;
  @override
  Widget build(BuildContext context) {
    final c = Color(rot ? 0xFFC62828 : 0xFFB45309);
    return Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: c.withValues(alpha: .12), border: Border.all(color: c, width: 1.5), borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children));
  }
}

/// Grosse Taste, mit nassen Handschuhen zu treffen. Ohne Farbe umrandet.
class HwTaste extends StatelessWidget {
  const HwTaste(this.text, this.onTap, {super.key, this.farbe, this.breit = false, this.primaer = false});
  final String text;
  final VoidCallback? onTap;
  final String? farbe;
  final bool primaer;

  /// Nimmt in [HwTasten] die ganze Zeile ein
  final bool breit;
  @override
  Widget build(BuildContext context) {
    final t = Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600));
    const min = Size(0, 56), rand = EdgeInsets.symmetric(horizontal: 10, vertical: 8);
    final form = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return farbe != null || primaer
        ? FilledButton(
            onPressed: onTap,
            style: FilledButton.styleFrom(minimumSize: min, padding: rand, shape: form, backgroundColor: farbe == null ? null : hexColor(farbe), foregroundColor: farbe == null ? null : Colors.white),
            child: t)
        : OutlinedButton(onPressed: onTap, style: OutlinedButton.styleFrom(minimumSize: min, padding: rand, shape: form), child: t);
  }
}

/// Tasten in zwei gleich breiten Spalten
class HwTasten extends StatelessWidget {
  const HwTasten(this.tasten, {super.key});
  final List<Widget> tasten;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(builder: (_, m) {
        const abstand = 8.0;
        return Wrap(spacing: abstand, runSpacing: abstand, children: [
          for (final t in tasten) SizedBox(width: t is HwTaste && !t.breit ? (m.maxWidth - abstand) / 2 : m.maxWidth, child: t),
        ]);
      }));
}

/// Auswahl als Chips mit Überschrift
class HwWahlChips<T> extends StatelessWidget {
  const HwWahlChips({super.key, this.titel, required this.werte, required this.an, required this.onTap, this.farbe, this.gesperrt, this.schluessel});
  final String? titel;
  final Map<T, String> werte;
  final bool Function(T) an;
  final void Function(T) onTap;
  final String Function(T)? farbe;
  final bool Function(T)? gesperrt;

  /// Anfang der Schlüssel für Tests: «schluessel-wert»
  final String? schluessel;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (titel != null) Padding(padding: const EdgeInsets.only(top: 12, bottom: 2), child: Text(titel!, style: const TextStyle(fontWeight: FontWeight.w600))),
        Wrap(spacing: 6, runSpacing: 2, children: [
          for (final e in werte.entries)
            ChoiceChip(
                key: schluessel == null ? null : Key('$schluessel-${e.key}'),
                label: Text(e.value, style: farbe != null && an(e.key) ? const TextStyle(color: Colors.white, fontWeight: FontWeight.w600) : null),
                selected: an(e.key),
                showCheckmark: farbe == null,
                selectedColor: farbe == null ? null : hexColor(farbe!(e.key)),
                onSelected: gesperrt?.call(e.key) == true ? null : (_) => onTap(e.key)),
        ]),
      ]);
}

/// Anzahl mit grossen Tasten − und +; null zeigt «?»
class HwZaehler extends StatelessWidget {
  const HwZaehler({super.key, required this.wert, required this.onChanged, this.weniger = 'Eine Person weniger', this.mehr = 'Eine Person mehr'});
  final int? wert;
  final ValueChanged<int> onChanged;
  final String weniger, mehr;
  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton.outlined(tooltip: trn(weniger), iconSize: 30, padding: const EdgeInsets.all(12), onPressed: (wert ?? 1) <= 1 ? null : () => onChanged(wert! - 1), icon: const Icon(Icons.remove)),
        SizedBox(width: 96, child: Text('${wert ?? '?'}', key: const Key('zaehler'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold))),
        IconButton.outlined(tooltip: trn(mehr), iconSize: 30, padding: const EdgeInsets.all(12), onPressed: () => onChanged((wert ?? 0) + 1), icon: const Icon(Icons.add)),
      ]);
}

/// Reiter eines Fensters: (Schlüssel, Titel mit Anzahl)
class HwReiter extends StatelessWidget {
  const HwReiter({super.key, required this.reiter, required this.offen, required this.onTap});
  final List<(String, String)> reiter;
  final String offen;
  final ValueChanged<String> onTap;
  @override
  Widget build(BuildContext context) => reiter.length < 2
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: SegmentedButton<String>(
              showSelectedIcon: false,
              style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4))),
              segments: [for (final (k, t) in reiter) ButtonSegment(value: k, label: Text(t, key: Key('reiter-$k'), maxLines: 1, overflow: TextOverflow.ellipsis))],
              selected: {offen},
              onSelectionChanged: (x) => onTap(x.first)));
}

/// Unterer Rand eines Fensters: bleibt stehen, während der Inhalt rollt
class HwFuss extends StatelessWidget {
  const HwFuss({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).dividerColor))),
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
      child: child);
}

/// Abschnittstitel
class HwTitel extends StatelessWidget {
  const HwTitel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text(text, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)));
}

/// Bezeichnung und Zahl in einer Zeile
class HwPosten extends StatelessWidget {
  const HwPosten(this.text, this.wert, {super.key, this.vor, this.nach});
  final String text, wert;
  final Widget? vor, nach;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        if (vor != null) ...[vor!, const SizedBox(width: 8)],
        Expanded(child: Text(text)),
        Text(wert, style: const TextStyle(fontWeight: FontWeight.bold)),
        ?nach,
      ]));
}
