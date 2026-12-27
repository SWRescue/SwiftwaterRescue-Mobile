// Reiter «Fläche» im Fenster «Hochwasser» (SWRescue/SwiftwaterRescue#248, Gegenstück zu flaechen-teil.ts der Web-App): Stand der
// überfluteten Fläche mit Verlauf und betroffenen Orten; die Einsatzleitung zeichnet neue Stände und Annahmen.
import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'ctx.dart';
import 'hochwasser_bausteine.dart';
import 'hochwasser_regeln.dart';
import 'kontrolle.dart';
import 'stellen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'util.dart';

const wasserFarbe = '#0b4aa2';

/// «Knietief, Strömung»: Die Tiefenklassen benennt die Organisation
String tiefenText(J f) => jb(f['stroemung']) ? '${js(f['tiefe'])}, ${tr('Strömung')}' : js(f['tiefe']);

class FlaecheTeil extends StatefulWidget {
  const FlaecheTeil({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<FlaecheTeil> createState() => _FlaecheTeilState();
}

class _FlaecheTeilState extends State<FlaecheTeil> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  HwWahl get w => s.hwWahl;
  bool _busy = false;

  String _name(Object? konto) => js(s.participants.where((p) => ji(p['user_id']) == kennung(konto)).firstOrNull?['name']);

  void _beginnen(bool erwartet) => setState(() => w
    ..stand = null
    ..entwurf = Flaechenentwurf(erwartet, erwartet ? tsDate(s.now + 7200) : null, [...jl(((erwartet ? s.flutErwartet : null) ?? s.flutAktuell)?['flaechen'])]));

  Future<void> _senden(String route, J body, String ok, VoidCallback danach) async {
    setState(() => _busy = true);
    final gut = await s.hwAct(route, body, ok);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (gut) danach();
    });
  }

  Future<void> _zeichnen(Flaechenentwurf e, J tiefe) async {
    final l = await map.drawArea('Tippe die Ecken der überfluteten Fläche an.', color: hexColor(tiefe['farbe']));
    if (l != null && l.length > 2) {
      e.flaechen.add({'punkte': hwPunkte(l), 'tiefe': tiefe['name'], 'farbe': tiefe['farbe'], 'rang': s.flutTiefen.indexWhere((t) => t['name'] == tiefe['name']), 'stroemung': e.stroemung});
    }
    map.openPanel('hw');
  }

  Future<void> _uhrzeit(Flaechenentwurf e) async {
    final v = e.zeit ?? DateTime.now(), t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(v));
    if (t == null || !mounted) return;
    // Beobachtet liegt zurück, erwartet voraus: Danach richtet sich der Tag
    final n = DateTime.now();
    var z = DateTime(n.year, n.month, n.day, t.hour, t.minute);
    if (e.erwartet && !z.isAfter(n)) z = z.add(const Duration(days: 1));
    if (!e.erwartet && z.isAfter(n)) z = z.subtract(const Duration(days: 1));
    setState(() => e.zeit = z);
  }

  Widget _formular(Flaechenentwurf e) {
    final tiefen = s.flutTiefen, tiefe = tiefen.where((t) => t['name'] == e.tiefe).firstOrNull ?? tiefen.firstOrNull;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      HwTitel(e.erwartet ? 'Erwartete Fläche' : 'Neuer Stand'),
      if (e.erwartet) const Mut('Annahme der Einsatzleitung, keine Beobachtung und keine Messung.'),
      Row(children: [
        Expanded(child: Text('${tr(e.erwartet ? 'Erwartet um' : 'Beobachtet um')}: ${e.zeit == null ? tr('jetzt') : zeitText(e.zeit!.millisecondsSinceEpoch / 1000, s.now)}')),
        smallBtn('Uhrzeit wählen', () => _uhrzeit(e)),
      ]),
      HwWahlChips<String>(
          schluessel: 'tiefe',
          titel: 'Wassertiefe',
          werte: {for (final t in tiefen) js(t['name']): js(t['name'])},
          an: (t) => t == tiefe?['name'],
          onTap: (t) => setState(() => e.tiefe = t)),
      SwitchListTile(
          key: const Key('flaeche-stroemung'), contentPadding: EdgeInsets.zero, value: e.stroemung, onChanged: (v) => setState(() => e.stroemung = v), title: const Text('mit Strömung')),
      HwTaste('+ Fläche zeichnen', key: const Key('flaeche-zeichnen'), tiefe == null ? null : () => _zeichnen(e, tiefe)),
      const SizedBox(height: 6),
      for (final f in e.flaechen)
        HwPosten(tiefenText(f), '',
            vor: Container(width: 22, height: 22, decoration: BoxDecoration(color: hexColor(f['farbe']), borderRadius: BorderRadius.circular(5))),
            nach: IconButton(tooltip: trn('Entfernen'), onPressed: () => setState(() => e.flaechen.remove(f)), icon: const Icon(Icons.close))),
      if (e.flaechen.isEmpty && !e.erwartet) const Mut('Ohne Fläche gespeichert heisst: kein Wasser mehr.'),
      HwTasten([
        HwTaste('Speichern', key: const Key('flaeche-speichern'), _busy || (e.erwartet && (e.flaechen.isEmpty || e.zeit == null))
            ? null
            : () => _senden(
                'incident/hw/flaeche',
                {
                  'anfrage': {
                    'erwartet': e.erwartet,
                    'zeit': e.zeit?.toUtc().toIso8601String(),
                    'flaechen': [for (final f in e.flaechen) {'punkte': f['punkte'], 'tiefe': f['tiefe'], 'stroemung': jb(f['stroemung'])}],
                  },
                },
                'Der Stand ist gespeichert.',
                () => w.entwurf = null), primaer: true),
        HwTaste('Abbrechen', () => setState(() => w.entwurf = null)),
      ]),
    ]);
  }

  /// Betroffene Orte je Tiefe: beobachtet, danach nur in der erwarteten Fläche
  Iterable<Widget> _betroffen(bool erwartet) sync* {
    final je = <String, List<J>>{};
    for (final b in jl(s.stellenLage['betroffen'])) {
      if (jb(b['erwartet']) == erwartet) (je[tiefenText(b)] ??= []).add(b);
    }
    if (je.isEmpty) return;
    yield HwTitel(erwartet ? 'Nur in der erwarteten Fläche' : 'In der Fläche');
    for (final z in je.entries) {
      yield HwZeile(farbe: wasserFarbe, children: [
        Text(z.key, style: const TextStyle(fontWeight: FontWeight.bold)),
        Wrap(spacing: 6, children: [
          for (final b in z.value)
            if (switch (b['art']) { 'stelle' => () => stelleOeffnen(s, map, js(b['id'])), 'gebiet' => () => kontrolleOeffnen(s, map, js(b['id'])), _ => null } case final f?)
              ActionChip(label: Text(js(b['name'])), onPressed: f)
            else
              Chip(label: Text(js(b['name']).isEmpty ? 'Einsatzort' : js(b['name']))),
        ]),
      ]);
    }
  }

  Widget _regler(List<J> verlauf, J x) {
    final i = verlauf.indexWhere((y) => y['id'] == x['id']);
    return Slider(
        key: const Key('flaeche-regler'),
        value: i.toDouble(),
        max: verlauf.length - 1,
        divisions: verlauf.length - 1,
        label: zeitText(zeitS(x['zeit']), s.now),
        semanticFormatterCallback: (_) => '${trn('Verlauf der überfluteten Fläche')}, ${zeitText(zeitS(x['zeit']), s.now)}',
        onChanged: (v) {
          w.stand = js(verlauf[v.round()]['id']);
          s.ping(); // die Karte zeigt denselben Stand
        });
  }

  @override
  Widget build(BuildContext context) {
    final e = w.entwurf;
    if (e != null && s.canManage) return _formular(e);
    final x = s.flutGezeigt, erwartet = jb(x?['erwartet']), t = x == null ? null : entwicklung(s.flutStaende, x['id']), wer = _name(x?['erfasstVon']);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      if (x == null)
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Mut('Noch keine überflutete Fläche gezeichnet.'))
      else ...[
        HwZeile(
            key: const Key('flaeche-stand'),
            farbe: wasserFarbe,
            onTap: jl(x['flaechen']).isEmpty ? null : () => hwZeigen(map, [for (final f in jl(x['flaechen'])) ...punkteVon(f['punkte'])]),
            children: [
              HwKopf(erwartet ? 'erwartet ${zeitText(zeitS(x['zeit']), s.now)}' : 'Stand ${zeitText(zeitS(x['zeit']), s.now)}',
                  erwartet ? 'Annahme' : (x['id'] == s.flutAktuell?['id'] ? 'aktuell' : 'früher')),
              Text([
                if (wer.isNotEmpty) tr('gezeichnet von $wer'),
                jl(x['flaechen']).isEmpty ? tr('kein Wasser mehr') : '${jn(x['hektaren']) ?? 0} ha',
                if (t != null) tr(t.waechst ? 'wächst seit ${zeitText(t.seit, s.now)}' : 'geht zurück seit ${zeitText(t.seit, s.now)}'),
              ].join(' · ')),
              if (erwartet) const Mut('Annahme der Einsatzleitung, keine Beobachtung und keine Messung.', size: 12),
            ]),
        if (s.flutVerlauf.length > 1) _regler(s.flutVerlauf, x),
      ],
      ..._betroffen(false),
      ..._betroffen(true),
      if (s.canManage && s.hwOffen && s.flutTiefen.isNotEmpty) ...[
        HwTasten([
          HwTaste('Neuer Stand', key: const Key('flaeche-neu'), () => _beginnen(false), primaer: true),
          HwTaste('Erwartete Fläche', key: const Key('flaeche-erwartet'), () => _beginnen(true)),
        ]),
        if (x != null)
          Align(
              alignment: Alignment.centerLeft,
              child: smallBtn('Stand entfernen', key: const Key('flaeche-entfernen'), _busy
                  ? null
                  : () async {
                      if (await confirmDlg(context,
                          'Den Stand ${zeitText(zeitS(x['zeit']), s.now)} entfernen? Das ist für Fehler gedacht; ist das Wasser weg, zeichne einen neuen Stand ohne Fläche.',
                          ok: 'Entfernen')) {
                        await _senden('incident/hw/flaeche/weg', {'stand': x['id']}, 'Gespeichert', () => w.stand = null);
                      }
                    })),
      ],
    ]);
  }
}
